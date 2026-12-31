#pragma once

// Use the pet's own amber-eyed profile in the notification area.
inline HICON nestIcon(const Frame& frame) {
    uint8_t sprite[H][W]{};
    int left=W,right=-1,top=H,bottom=-1;
    auto p=frame.rows;
    for (int y=0;y<H;++y) {
        int x=*p++,n=*p++;
        for (int i=0;i<n;++i) {
            if (*p) {
                left=std::min(left,x+i); right=std::max(right,x+i);
                top=std::min(top,y); bottom=std::max(bottom,y);
            }
            sprite[y][x+i]=*p++;
        }
    }
    constexpr int n=32;
    if (right<left || bottom<top) return nullptr;
    int width=right-left+1,height=bottom-top+1;
    int span=std::max(width,height);
    BITMAPINFO info{};
    auto& bi=info.bmiHeader;
    bi.biSize=sizeof(bi); bi.biWidth=n; bi.biHeight=-n;
    bi.biPlanes=1; bi.biBitCount=32; bi.biCompression=BI_RGB;
    void* buffer=nullptr;
    HBITMAP bmp=CreateDIBSection(nullptr,&info,DIB_RGB_COLORS,&buffer,nullptr,0);
    if (!bmp) return nullptr;
    auto pixels=static_cast<uint32_t*>(buffer);
    uint8_t transparent[n*n/8]{};
    for (int y=0;y<n;++y) for (int x=0;x<n;++x) {
        int sx=((2*x+1)*span+n*(span+width))/(2*n)-span;
        int sy=((2*y+1)*span+n*(span+height))/(2*n)-span;
        int ink=sx>=0 && sx<width && sy>=0 && sy<height?sprite[top+sy][left+sx]:0;
        pixels[y*n+x]=palette[ink];
        if (!ink) transparent[(y*n+x)/8]|=uint8_t(0x80>>(x%8));
    }
    HBITMAP mask=CreateBitmap(n,n,1,1,transparent);
    ICONINFO ii{}; ii.fIcon=TRUE; ii.hbmColor=bmp; ii.hbmMask=mask;
    HICON icon=mask?CreateIconIndirect(&ii):nullptr;
    DeleteObject(bmp);
    if (mask) DeleteObject(mask);
    return icon;
}

struct Nest {
    static constexpr UINT callback=WM_APP+12;
    NOTIFYICONDATAW data{};
    bool installed=false;
    UINT shellRestart=0;
    bool add(HWND owner) {
        if (installed) return true;
        data.cbSize=sizeof(data); data.hWnd=owner; data.uID=1;
        data.uCallbackMessage=callback;
        data.uFlags=NIF_ICON|NIF_MESSAGE|NIF_TIP;
        lstrcpyW(data.szTip,L"召回");
        if (!data.hIcon) data.hIcon=nestIcon(clips[HeadIcon].frame[0]);
        if (!data.hIcon || !Shell_NotifyIconW(NIM_ADD,&data)) return false;
        installed=true;
        return true;
    }
    void remove() {
        if (installed) Shell_NotifyIconW(NIM_DELETE,&data);
        installed=false;
        if (data.hIcon) DestroyIcon(data.hIcon);
        data={};
    }
    POINT target(RECT work) const {
        NOTIFYICONIDENTIFIER id{};
        id.cbSize=sizeof(id); id.hWnd=data.hWnd; id.uID=data.uID;
        RECT r{};
        MONITORINFO mi{}; mi.cbSize=sizeof(mi);
        GetMonitorInfoW(MonitorFromPoint({0,0},MONITOR_DEFAULTTOPRIMARY),&mi);
        const auto& m=mi.rcMonitor;
        if (installed && Shell_NotifyIconGetRect(&id,&r)==S_OK && r.right>r.left && r.bottom>r.top) {
            POINT center{(r.left+r.right)/2,(r.top+r.bottom)/2};
            if (PtInRect(&m,center) && center.y>=work.bottom-2) return center;
        }
        // A folded icon may have no on-screen rectangle. Land at the overflow
        // end of the notification area instead of jumping off the monitor.
        HWND bar=FindWindowW(L"Shell_TrayWnd",nullptr);
        HWND tray=bar?FindWindowExW(bar,nullptr,L"TrayNotifyWnd",nullptr):nullptr;
        LONG x=work.right-std::min(175L,(work.right-work.left)/6);
        if (tray && GetWindowRect(tray,&r) && r.left>work.left && r.left<work.right-8)
            x=r.left+std::min(16L,(r.right-r.left)/2);
        return {x,std::max(work.bottom-1,(work.bottom+m.bottom)/2)};
    }
};
