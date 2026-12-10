// Runs one call into a live folder plugin (the Mac's Sources/CraPluginHost, on QuickJS instead of
// JavaScriptCore): the script and its input arrive as one line on stdin, the result (or a session
// request, answered on stdin) goes out on stdout, in the Mac's protocol (CraCore
// LiveFolderPluginProcess). Plugins can come from a ZIP someone downloaded, so before this process
// reads the script it turns on the mitigations a process can set for itself: no code made at run
// time, no DLLs but Microsoft's, no extension points. Cra starts it in an AppContainer with no
// capabilities (no network, none of the user's files) and a job that allows no child process, so
// all a plugin can reach is the pipe to Cra, which checks each request.
#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "quickjs.h"
#include "CraPluginHostCore.h"

/// A line can carry a session response, which Cra caps at 4 MiB, JSON-escaped.
#define MAX_LINE (16 * 1024 * 1024)

static void send_line(const char *text, size_t length) {
    fwrite(text, 1, length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

/// What is sent when JavaScript cannot say it any more (out of memory, a broken driver).
static void fatal(const char *message) {
    char line[512];
    int n = snprintf(line, sizeof line, "{\"type\":\"error\",\"message\":\"%s\",\"state\":{}}", message);
    if (n > 0) send_line(line, (size_t)(n < (int)sizeof line ? n : (int)sizeof line - 1));
    exit(1);
}

/// __send(text): one line to Cra.
static JSValue js_send(JSContext *ctx, JSValue this_val, int argc, JSValue *argv) {
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "send needs a string");
    size_t length = 0;
    const char *text = JS_ToCStringLen(ctx, &length, argv[0]);
    if (!text) return JS_EXCEPTION;
    send_line(text, length);
    JS_FreeCString(ctx, text);
    return JS_UNDEFINED;
}

/// __read(): Cra's next line, without its line end, or null once the pipe has closed.
static JSValue js_read(JSContext *ctx, JSValue this_val, int argc, JSValue *argv) {
    (void)this_val; (void)argc; (void)argv;
    size_t capacity = 64 * 1024, length = 0;
    char *buffer = malloc(capacity);
    if (!buffer) return JS_ThrowOutOfMemory(ctx);
    int c;
    while ((c = fgetc(stdin)) != EOF && c != '\n') {
        if (length + 1 >= capacity) {
            if (capacity >= MAX_LINE) { free(buffer); return JS_ThrowRangeError(ctx, "Plugin message exceeds the size limit"); }
            capacity *= 2;
            char *grown = realloc(buffer, capacity);
            if (!grown) { free(buffer); return JS_ThrowOutOfMemory(ctx); }
            buffer = grown;
        }
        buffer[length++] = (char)c;
    }
    if (c == EOF && length == 0) { free(buffer); return JS_NULL; }
    if (length > 0 && buffer[length - 1] == '\r') length--;
    JSValue line = JS_NewStringLen(ctx, buffer, length);
    free(buffer);
    return line;
}

/// The mitigations a process can turn on for itself, once QuickJS is loaded and warmed up.
static int lock_down(void) {
    PROCESS_MITIGATION_DYNAMIC_CODE_POLICY dynamic = {0};
    dynamic.ProhibitDynamicCode = 1;
    if (!SetProcessMitigationPolicy(ProcessDynamicCodePolicy, &dynamic, sizeof dynamic)) return 0;
    PROCESS_MITIGATION_BINARY_SIGNATURE_POLICY signature = {0};
    signature.MicrosoftSignedOnly = 1;
    if (!SetProcessMitigationPolicy(ProcessSignaturePolicy, &signature, sizeof signature)) return 0;
    PROCESS_MITIGATION_EXTENSION_POINT_DISABLE_POLICY extensions = {0};
    extensions.DisableExtensionPoints = 1;
    if (!SetProcessMitigationPolicy(ProcessExtensionPointDisablePolicy, &extensions, sizeof extensions)) return 0;
    PROCESS_MITIGATION_IMAGE_LOAD_POLICY images = {0};
    images.NoRemoteImages = 1;
    images.NoLowMandatoryLabelImages = 1;
    images.PreferSystem32Images = 1;
    if (!SetProcessMitigationPolicy(ProcessImageLoadPolicy, &images, sizeof images)) return 0;
    return 1;
}

/// The Mac host's wrapper, in one script: it reads the invocation, gives the plugin `cra.session.fetch`
/// over the pipe, runs the method and writes the result or the error. The pipe's own functions are
/// taken off the global object first, so a plugin can only speak through `cra`.
static const char driver[] =
    "(function () {\n"
    "  const send = globalThis.__send, read = globalThis.__read;\n"
    "  delete globalThis.__send; delete globalThis.__read;\n"
    "  function strings(state) {\n"
    "    const out = {};\n"
    "    if (state && typeof state === 'object') for (const k of Object.keys(state)) if (typeof state[k] === 'string') out[k] = state[k];\n"
    "    return out;\n"
    "  }\n"
    "  try {\n"
    "    const line = read();\n"
    "    const invocation = line === null ? null : JSON.parse(line);\n"
    "    if (!invocation || typeof invocation.script !== 'string' || typeof invocation.method !== 'string')\n"
    "      throw new Error('Invalid plugin invocation');\n"
    "    const cra = Object.freeze({session: Object.freeze({fetch(url, options = {}) {\n"
    "      send(JSON.stringify({type: 'fetch', request: JSON.stringify({url, ...options})}));\n"
    "      const reply = read();\n"
    "      const response = reply === null ? {error: 'Session transport closed'} : JSON.parse(reply);\n"
    "      if (response.error) throw new Error(response.error);\n"
    "      return response;\n"
    "    }})});\n"
    "    const plugin = (new Function('cra', invocation.script))(cra);\n"
    "    const method = invocation.method, input = invocation.input === undefined ? {} : invocation.input;\n"
    "    if (!plugin || !Object.prototype.hasOwnProperty.call(plugin, method) || typeof plugin[method] !== 'function')\n"
    "      throw new Error('Unknown plugin method');\n"
    "    const result = plugin[method](input);\n"
    "    if (result && typeof result.then === 'function') throw new Error('Plugin methods must return synchronously');\n"
    "    const json = JSON.stringify(result);\n"
    "    if (json === undefined) throw new Error('Plugin returned no result');\n"
    "    send(JSON.stringify({type: 'result', json}));\n"
    "    return true;\n"
    "  } catch (error) {\n"
    "    send(JSON.stringify({type: 'error', message: String(error), state: strings(error && error.state)}));\n"
    "    return false;\n"
    "  }\n"
    "})()";

/// The engine's lazily made parts (regular expressions, Unicode tables, dates, JSON) used once
/// before the lock-down, as the Mac host warms JavaScriptCore before its sandbox.
static const char warm_up[] =
    "/\\p{L}+/u.test('\\u00e9'); '\\u00c4'.normalize('NFD').toLowerCase(); 'a'.localeCompare('b');"
    "Date.parse('2026-11-06T12:00:00.123+0300'); new Date(0).toISOString(); JSON.stringify({a: [1]});"
    "encodeURIComponent('\\u00e9 ?'); parseInt('ff', 16); String.fromCodePoint(0x1F600);"
    "new Function('return 1')();";

int cra_plugin_host_main(void) {
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
    JSRuntime *runtime = JS_NewRuntime();
    if (!runtime) fatal("Plugin host could not start");
    JS_SetMemoryLimit(runtime, 256 * 1024 * 1024);
    JS_SetMaxStackSize(runtime, 1024 * 1024);
    JSContext *context = JS_NewContext(runtime);
    if (!context) fatal("Plugin host could not start");

    JSValue warmed = JS_Eval(context, warm_up, sizeof warm_up - 1, "<warm-up>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(warmed)) fatal("Plugin host could not start");
    JS_FreeValue(context, warmed);
    if (!lock_down()) fatal("Sandbox failed");

    JSValue global = JS_GetGlobalObject(context);
    JS_SetPropertyStr(context, global, "__send", JS_NewCFunction(context, js_send, "__send", 1));
    JS_SetPropertyStr(context, global, "__read", JS_NewCFunction(context, js_read, "__read", 0));
    JS_FreeValue(context, global);

    JSValue ran = JS_Eval(context, driver, sizeof driver - 1, "<cra>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(ran)) fatal("Plugin failed");
    int ok = JS_ToBool(context, ran);
    JS_FreeValue(context, ran);
    // The process ends here; freeing the runtime first would only cost time.
    exit(ok ? 0 : 1);
}
