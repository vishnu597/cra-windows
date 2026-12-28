These raw DEFLATE streams exercise the same size limits on systems without Apple Compression.
Regenerate with Python's zlib.compressobj(wbits=-15), using compress(data) + flush().

* easel-64MiB holds 64 MiB of zero bytes.
* boost-48MiB holds 48 MiB of ASCII spaces.
* boost-limit and boost-over hold the baseJSON from SharedBoostTests.enforcesExactDecompressedJSONBoundaryAndRejectsBadStreams padded with spaces to 262,144 and 262,145 bytes.
