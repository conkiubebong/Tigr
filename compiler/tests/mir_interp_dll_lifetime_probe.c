/* Private Win64 fixture. Build as tigr_interp_dll_lifetime_probe.dll beside
   the native mir_interp_dll_lifetime driver. No DLL entry point is needed. */

__declspec(dllexport) long long probe_add_two(long long value)
{
    return value + 2;
}

__declspec(dllexport) long long probe_invoke(long long (*callback)(long long), long long value)
{
    return callback(value) + 1;
}
