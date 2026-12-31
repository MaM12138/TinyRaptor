#pragma once

// Nothing is registered on first run. Only the user's explicit clicks write
// preferences, and the login entry is the source of truth for its own switch.
struct Preferences {
    static constexpr wchar_t key[]=L"Software\\TaskbarRaptor";
    static constexpr wchar_t run[]=L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
    static constexpr wchar_t app[]=L"TaskbarRaptor";
    int halves=2;
    bool startup=false, fullscreen=false, through=false;

    static DWORD read(const wchar_t* name,DWORD fallback=0) {
        DWORD value=0,n=sizeof(value);
        return RegGetValueW(HKEY_CURRENT_USER,key,name,RRF_RT_REG_DWORD,nullptr,&value,&n)
               ==ERROR_SUCCESS?value:fallback;
    }
    static bool save(const wchar_t* name,DWORD value) {
        return RegSetKeyValueW(HKEY_CURRENT_USER,key,name,REG_DWORD,&value,sizeof(value))==ERROR_SUCCESS;
    }
    static bool command(wchar_t (&out)[512]) {
        out[0]=L'"';
        DWORD n=GetModuleFileNameW(nullptr,out+1,496);
        if (!n || n>=496) return false;
        lstrcpyW(out+1+n,L"\" --startup");
        return true;
    }
    static bool enabled() {
        wchar_t cmd[512]{}, value[512]{};
        DWORD n=sizeof(value);
        return command(cmd) && RegGetValueW(HKEY_CURRENT_USER,run,app,RRF_RT_REG_SZ,
            nullptr,value,&n)==ERROR_SUCCESS && lstrcmpiW(value,cmd)==0;
    }
    bool toggleStartup() {
        wchar_t cmd[512]{};
        if (!command(cmd)) return false;
        if (startup) {
            if (enabled() && RegDeleteKeyValueW(HKEY_CURRENT_USER,run,app)!=ERROR_SUCCESS) return false;
        } else {
            DWORD n=(lstrlenW(cmd)+1)*sizeof(wchar_t);
            if (n>260*sizeof(wchar_t) ||
                RegSetKeyValueW(HKEY_CURRENT_USER,run,app,REG_SZ,cmd,n)!=ERROR_SUCCESS) return false;
        }
        startup=enabled();
        return true;
    }
    void load() {
        halves=std::clamp(int(read(L"HalfSteps",2)),2,4);
        fullscreen=read(L"HideFullscreen")==1;
        through=read(L"ClickThrough")==1;
        startup=enabled();
    }
};

inline bool coversMonitor(RECT client,RECT monitor) {
    return client.left<=monitor.left && client.top<=monitor.top &&
           client.right>=monitor.right && client.bottom>=monitor.bottom;
}

inline bool fullscreenOnPrimary(HWND petWindow,HWND menuWindow) {
    HWND fg=GetForegroundWindow();
    if (!fg || fg==petWindow || fg==menuWindow || fg==GetShellWindow() ||
        fg==GetDesktopWindow() || IsIconic(fg) || !IsWindowVisible(fg)) return false;
    wchar_t cls[64]{};
    GetClassNameW(fg,cls,64);
    if (!lstrcmpW(cls,L"Progman") || !lstrcmpW(cls,L"WorkerW") ||
        !lstrcmpW(cls,L"Shell_TrayWnd")) return false;
    RECT client{};
    POINT origin{};
    MONITORINFO info{};
    info.cbSize=sizeof(info);
    if (!GetClientRect(fg,&client) || !ClientToScreen(fg,&origin) ||
        !GetMonitorInfoW(MonitorFromPoint({0,0},MONITOR_DEFAULTTOPRIMARY),&info)) return false;
    OffsetRect(&client,origin.x,origin.y);
    return coversMonitor(client,info.rcMonitor);
}
