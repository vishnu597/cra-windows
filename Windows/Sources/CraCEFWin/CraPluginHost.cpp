// The live folder plugin host's launcher (CraCEFWin.h, cra_plugin_host_*): CraPluginHost.exe, the
// QuickJS host next to Cra.exe, starts in an AppContainer with no capabilities (no network, none of
// the user's files, no other app's objects), in a job that kills it with its handle and lets it
// start no process of its own, with its stdin and stdout as the only handles it inherits. That is
// the Windows counterpart of the Mac host's Seatbelt profile: all a plugin can reach is the pipe to
// Cra. Nothing here touches CEF. Any thread.
#include "CraCEFWin.h"

#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <userenv.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>

struct CraPluginHost {
    HANDLE process = nullptr;
    HANDLE job = nullptr;
    HANDLE input = nullptr;   // Cra writes, the host reads (its stdin)
    HANDLE output = nullptr;  // the host writes (its stdout), Cra reads
    std::string pending;      // read past the last line handed out
};

namespace {

const wchar_t kContainerName[] = L"Cra.PluginHost";

std::wstring Wide(const char *utf8) {
    if (!utf8 || !*utf8) return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring out(n > 0 ? n - 1 : 0, L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
    return out;
}

void Fail(char *error, size_t size, const char *what, DWORD code) {
    if (error && size) snprintf(error, size, "%s (error %lu)", what, static_cast<unsigned long>(code));
}

/// The container's SID, made the first time Cra runs a plugin.
PSID ContainerSID() {
    PSID sid = nullptr;
    HRESULT hr = CreateAppContainerProfile(kContainerName, L"Cra plug-in host",
                                           L"Runs Cra's live folder plug-ins without network or file access",
                                           nullptr, 0, &sid);
    if (hr == HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS)) hr = DeriveAppContainerSidFromAppContainerName(kContainerName, &sid);
    return SUCCEEDED(hr) ? sid : nullptr;
}

/// The container may read and run what is in Cra's folder (the host and the DLLs it loads), and
/// nothing else of the user's: once per run of Cra, as an update can replace the files.
bool GrantFolder(const std::wstring &folder, PSID sid, DWORD *code) {
    static std::mutex lock;
    static bool granted = false;
    std::lock_guard<std::mutex> hold(lock);
    if (granted) return true;
    PACL old = nullptr, updated = nullptr;
    PSECURITY_DESCRIPTOR descriptor = nullptr;
    DWORD status = GetNamedSecurityInfoW(folder.c_str(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr,
                                         &old, nullptr, &descriptor);
    if (status == ERROR_SUCCESS) {
        EXPLICIT_ACCESS_W access = {};
        access.grfAccessPermissions = GENERIC_READ | GENERIC_EXECUTE;
        access.grfAccessMode = GRANT_ACCESS;
        access.grfInheritance = SUB_CONTAINERS_AND_OBJECTS_INHERIT;
        access.Trustee.TrusteeForm = TRUSTEE_IS_SID;
        access.Trustee.TrusteeType = TRUSTEE_IS_WELL_KNOWN_GROUP;
        access.Trustee.ptstrName = static_cast<LPWSTR>(sid);
        status = SetEntriesInAclW(1, &access, old, &updated);
    }
    if (status == ERROR_SUCCESS) {
        status = SetNamedSecurityInfoW(const_cast<LPWSTR>(folder.c_str()), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                                       nullptr, nullptr, updated, nullptr);
    }
    if (updated) LocalFree(updated);
    if (descriptor) LocalFree(descriptor);
    if (status != ERROR_SUCCESS) {
        *code = status;
        return false;
    }
    granted = true;
    return true;
}

/// The job the host runs in: one process, its memory capped, gone when Cra's handle to the job closes.
HANDLE MakeJob() {
    HANDLE job = CreateJobObjectW(nullptr, nullptr);
    if (!job) return nullptr;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_ACTIVE_PROCESS |
        JOB_OBJECT_LIMIT_PROCESS_MEMORY | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
    limits.BasicLimitInformation.ActiveProcessLimit = 1;
    limits.ProcessMemoryLimit = 512 * 1024 * 1024;
    JOBOBJECT_BASIC_UI_RESTRICTIONS ui = {};
    ui.UIRestrictionsClass = JOB_OBJECT_UILIMIT_DESKTOP | JOB_OBJECT_UILIMIT_DISPLAYSETTINGS | JOB_OBJECT_UILIMIT_EXITWINDOWS |
        JOB_OBJECT_UILIMIT_GLOBALATOMS | JOB_OBJECT_UILIMIT_HANDLES | JOB_OBJECT_UILIMIT_READCLIPBOARD |
        JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS | JOB_OBJECT_UILIMIT_WRITECLIPBOARD;
    if (SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof limits) &&
        SetInformationJobObject(job, JobObjectBasicUIRestrictions, &ui, sizeof ui)) return job;
    DWORD code = GetLastError();
    CloseHandle(job);
    SetLastError(code);
    return nullptr;
}

void CloseAll(CraPluginHost *host) {
    for (HANDLE *h : {&host->input, &host->output, &host->process, &host->job}) {
        if (*h) CloseHandle(*h);
        *h = nullptr;
    }
}

}  // namespace

extern "C" CraPluginHost *cra_plugin_host_start(const char *exe_path, char *error, size_t error_size) {
    std::wstring exe = Wide(exe_path);
    std::wstring folder = exe.substr(0, exe.find_last_of(L"\\/"));
    PSID sid = ContainerSID();
    if (!sid) {
        Fail(error, error_size, "Could not make the plug-in sandbox", GetLastError());
        return nullptr;
    }
    // A folder Cra may not change (an install for every user, under Program Files) already lets
    // every app container read it: the start below says whether the host could load.
    DWORD code = 0;
    GrantFolder(folder, sid, &code);

    HANDLE job = MakeJob();
    if (!job) {
        Fail(error, error_size, "Could not confine the plug-in host", GetLastError());
        FreeSid(sid);
        return nullptr;
    }

    SECURITY_ATTRIBUTES inherit = {sizeof inherit, nullptr, TRUE};
    HANDLE childIn = nullptr, parentIn = nullptr, parentOut = nullptr, childOut = nullptr;
    if (!CreatePipe(&childIn, &parentIn, &inherit, 0) || !CreatePipe(&parentOut, &childOut, &inherit, 0)) {
        Fail(error, error_size, "Could not make the plug-in pipe", GetLastError());
        for (HANDLE h : {childIn, parentIn, parentOut, childOut, job}) if (h) CloseHandle(h);
        FreeSid(sid);
        return nullptr;
    }
    SetHandleInformation(parentIn, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(parentOut, HANDLE_FLAG_INHERIT, 0);

    SECURITY_CAPABILITIES capabilities = {};
    capabilities.AppContainerSid = sid;
    HANDLE inherited[] = {childIn, childOut};
    DWORD childPolicy = PROCESS_CREATION_CHILD_PROCESS_RESTRICTED;
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 4, 0, &size);
    auto *attributes = static_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(HeapAlloc(GetProcessHeap(), 0, size));
    bool ready = attributes && InitializeProcThreadAttributeList(attributes, 4, 0, &size) &&
        UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, &capabilities,
                                  sizeof capabilities, nullptr, nullptr) &&
        UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited, sizeof inherited,
                                  nullptr, nullptr) &&
        UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY, &childPolicy,
                                  sizeof childPolicy, nullptr, nullptr) &&
        // Born in the job. Put there after it started, the host stayed behind, suspended for good, when Cra ended
        // between the two (seen on a PC, 53 minutes old).
        UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST, &job, sizeof job, nullptr, nullptr);

    STARTUPINFOEXW startup = {};
    startup.StartupInfo.cb = sizeof startup;
    startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    startup.StartupInfo.hStdInput = childIn;
    startup.StartupInfo.hStdOutput = childOut;
    startup.StartupInfo.hStdError = nullptr;
    startup.lpAttributeList = attributes;
    PROCESS_INFORMATION info = {};
    std::wstring command = L"\"" + exe + L"\"";
    // DETACHED_PROCESS: no console at all. With CREATE_NO_WINDOW Windows still starts a hidden console host for the
    // console-subsystem host, which the restricted child-process policy and the container refuse, and the host died
    // in its DLLs' start-up with 0xC0000142 before it ran a line (PC test, 13 Dec 2026). Its stdin and stdout are the
    // pipes in STARTUPINFO, which the C runtime takes without a console.
    bool started = ready && CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, TRUE,
                                           EXTENDED_STARTUPINFO_PRESENT | DETACHED_PROCESS,
                                           nullptr, folder.c_str(), &startup.StartupInfo, &info);
    DWORD startError = GetLastError();
    if (attributes) {
        DeleteProcThreadAttributeList(attributes);
        HeapFree(GetProcessHeap(), 0, attributes);
    }
    CloseHandle(childIn);
    CloseHandle(childOut);
    FreeSid(sid);
    auto *host = new CraPluginHost();
    host->input = parentIn;
    host->output = parentOut;
    host->job = job;
    if (!started) {
        Fail(error, error_size, "Could not start the plug-in host", startError);
        CloseAll(host);
        delete host;
        return nullptr;
    }
    host->process = info.hProcess;

    CloseHandle(info.hThread);
    return host;
}

extern "C" int cra_plugin_host_write(CraPluginHost *host, const char *data, size_t length) {
    if (!host || !host->input) return 0;
    while (length > 0) {
        DWORD wrote = 0;
        DWORD chunk = static_cast<DWORD>(length > 1 << 20 ? 1 << 20 : length);
        if (!WriteFile(host->input, data, chunk, &wrote, nullptr) || wrote == 0) return 0;
        data += wrote;
        length -= wrote;
    }
    return 1;
}

extern "C" long long cra_plugin_host_read_line(CraPluginHost *host, char **line, size_t max) {
    *line = nullptr;
    if (!host || !host->output) return -1;
    for (;;) {
        size_t end = host->pending.find('\n');
        if (end != std::string::npos) {
            char *out = static_cast<char *>(malloc(end + 1));
            if (!out) return -1;
            memcpy(out, host->pending.data(), end);
            out[end] = '\0';
            host->pending.erase(0, end + 1);
            *line = out;
            return static_cast<long long>(end);
        }
        if (host->pending.size() > max) return -2;
        char buffer[65536];
        DWORD read = 0;
        if (!ReadFile(host->output, buffer, sizeof buffer, &read, nullptr) || read == 0) return -1;
        host->pending.append(buffer, read);
    }
}

extern "C" void cra_plugin_host_free_line(char *line) { free(line); }

extern "C" unsigned long cra_plugin_host_exit_code(CraPluginHost *host) {
    if (!host || !host->process) return 0;
    WaitForSingleObject(host->process, 2000);
    DWORD code = STILL_ACTIVE;
    GetExitCodeProcess(host->process, &code);
    return code;
}

extern "C" void cra_plugin_host_kill(CraPluginHost *host) {
    if (host && host->job) TerminateJobObject(host->job, 1);
}

extern "C" void cra_plugin_host_close(CraPluginHost *host) {
    if (!host) return;
    cra_plugin_host_kill(host);
    if (host->process) WaitForSingleObject(host->process, 5000);
    CloseAll(host);
    delete host;
}
