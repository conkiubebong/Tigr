/* Private Win64 fixture. Build as tigr_interp_dll_lifetime_probe.dll beside
   the native mir_interp_dll_lifetime driver. Use DllMain as the entry point. */

static long long (*detach_callback)(long long);
static long long *detach_result;

int DllMain(void *module, unsigned long reason, void *reserved)
{
    if (reason == 0 && detach_callback && detach_result)
        *detach_result = detach_callback(37);
    return 1;
}

__declspec(dllexport) void probe_on_detach(long long (*callback)(long long), long long *result)
{
    detach_callback = callback;
    detach_result = result;
}

__declspec(dllexport) long long probe_add_two(long long value)
{
    return value + 2;
}

__declspec(dllexport) long long probe_invoke(long long (*callback)(long long), long long value)
{
    return callback(value) + 1;
}
