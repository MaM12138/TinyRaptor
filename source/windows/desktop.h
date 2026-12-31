#pragma once
#include "nest.h"

Preferences settings;
BubbleMenu menu;
Nest tray;
bool transparent=false, fullscreenHidden=false;
ULONGLONG hiddenAt=0, lastDraw=0;
int pressedItem=BubbleMenu::None;
bool mouseWasDown=false;

void setThrough(HWND owner,bool enabled) {
    if (enabled==transparent) return;
    auto styles=GetWindowLongPtrW(owner,GWL_EXSTYLE);
    styles=enabled?styles|WS_EX_TRANSPARENT:styles&~LONG_PTR(WS_EX_TRANSPARENT);
    SetWindowLongPtrW(owner,GWL_EXSTYLE,styles);
    transparent=enabled;
}

void inputStyle(HWND owner) {
    bool bypass=settings.through && !menu.open && !(GetAsyncKeyState(VK_MENU)&0x8000);
    setThrough(owner,pet.inTransit() || bypass);
}

void resumeClocks(ULONGLONG since) {
    ULONGLONG elapsed=GetTickCount64()-since;
    pet.start+=elapsed;
    if (pet.attention.held) pet.attention.since+=elapsed;
}

void closeMenu(HWND owner) {
    if (!menu.open) return;
    if (GetCapture()==menu.hwnd) ReleaseCapture();
    ShowWindow(menu.hwnd,SW_HIDE);
    resumeClocks(menu.started);
    menu.open=false;
    menu.hover=pressedItem=BubbleMenu::None;
    inputStyle(owner);
    SetTimer(owner,1,10,nullptr);
}

void locateMenu() {
    const auto& s=pet.surface;
    int top=H,front=W-1;
    for (int y=0;y<H && top==H;++y)
        for (int x=0;x<W;++x) if (s.hit[y][x]) { top=y; break; }
    while (front>0) {
        bool present=false;
        for (int y=0;y<H;++y) if (s.hit[y][front]) { present=true; break; }
        if (present) break;
        --front;
    }
    int nose=s.screen.x+s.edge[s.direction>0?front:W-1-front];
    int center=int(pet.currentX()+pet.facing*13*s.scale);
    menu.place(pet.work,center,s.screen.y+s.edge[top],nose);
}

bool openMenu(HWND owner) {
    if (pet.inTransit() || pet.atHome || fullscreenHidden) return false;
    releasePet(owner);
    int height=pet.work.bottom-pet.work.top;
    int unit=std::clamp(int(std::lround(pet.surface.scale)),height>=720?2:1,4);
    while (unit>1 && (unit*BubbleMenu::width>pet.work.right-pet.work.left ||
           unit*BubbleMenu::height>height-H*pet.surface.scale)) --unit;
    if (!menu.prepare(unit)) return false;
    settings.startup=Preferences::enabled();
    locateMenu();
    menu.started=lastDraw=GetTickCount64();
    menu.open=true; mouseWasDown=true;
    if (!menu.paint(settings,lastDraw)) { menu.open=false; return false; }
    KillTimer(owner,1);
    inputStyle(owner);
    ShowWindow(menu.hwnd,SW_SHOWNOACTIVATE);
    return true;
}

void tickMenu(HWND owner) {
    POINT cursor{};
    if (!GetCursorPos(&cursor)) return;
    bool button=(GetAsyncKeyState(VK_LBUTTON)&0x8000) || (GetAsyncKeyState(VK_RBUTTON)&0x8000);
    if ((GetAsyncKeyState(VK_ESCAPE)&0x8000) ||
        (button && !mouseWasDown && !menu.contains(cursor))) {
        closeMenu(owner);
        return;
    }
    mouseWasDown=button;
    int hover=menu.contains(cursor)?menu.at((cursor.x-menu.pos.x)/menu.unit,
        (cursor.y-menu.pos.y)/menu.unit):BubbleMenu::None;
    ULONGLONG now=GetTickCount64();
    if (hover!=menu.hover || now-lastDraw>=120) {
        menu.hover=hover;
        menu.paint(settings,now);
        lastDraw=now;
    }
}

void watchFullscreen(HWND owner) {
    if (pet.atHome || pet.inTransit()) return;
    bool hide=settings.fullscreen && fullscreenOnPrimary(owner,menu.hwnd);
    if (hide==fullscreenHidden) return;
    if (hide) {
        closeMenu(owner);
        releasePet(owner);
        hiddenAt=GetTickCount64();
        KillTimer(owner,1); KillTimer(owner,2);
        ShowWindow(owner,SW_HIDE);
    } else {
        resumeClocks(hiddenAt);
        inputStyle(owner);
        pet.show(owner);
        ShowWindow(owner,SW_SHOWNOACTIVATE);
        SetTimer(owner,1,10,nullptr); SetTimer(owner,2,25,nullptr);
    }
    fullscreenHidden=hide;
}

void summon(HWND owner,bool clicked=false) {
    if (!pet.atHome && !pet.homing) return;
    if (pet.atHome && clicked) {
        POINT cursor{};
        if (GetCursorPos(&cursor) && cursor.x>=pet.work.left && cursor.x<pet.work.right &&
            cursor.y>pet.work.top+(pet.work.bottom-pet.work.top)/2)
            pet.nest=cursor;
    }
    tray.remove();
    pet.recall(GetTickCount64());
    inputStyle(owner);
    pet.show(owner);
    ShowWindow(owner,SW_SHOWNOACTIVATE);
    SetWindowPos(owner,HWND_TOPMOST,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE);
    SetTimer(owner,1,10,nullptr); SetTimer(owner,2,25,nullptr);
    if (settings.fullscreen) SetTimer(owner,3,500,nullptr);
}

void selectItem(HWND owner,int item) {
    if (item<0 || !menu.open) return;
    if (item<=BubbleMenu::Double) {
        int size=item+2;
        if (size!=settings.halves && pet.layout(size)) {
            settings.halves=size;
            Preferences::save(L"HalfSteps",size);
            pet.show(owner);
            locateMenu();
        }
    } else if (item==BubbleMenu::Login) {
        settings.toggleStartup();
    } else if (item==BubbleMenu::Fullscreen) {
        settings.fullscreen=!settings.fullscreen;
        Preferences::save(L"HideFullscreen",settings.fullscreen);
        if (settings.fullscreen) SetTimer(owner,3,500,nullptr);
        else KillTimer(owner,3);
    } else if (item==BubbleMenu::Pass) {
        settings.through=!settings.through;
        Preferences::save(L"ClickThrough",settings.through);
    } else if (item==BubbleMenu::Home) {
        // Reserve the recall icon first. If Explorer is unavailable, the
        // dinosaur stays visible and the user can retry.
        if (!tray.add(owner)) return;
        closeMenu(owner);
        pet.goHome(tray.target(pet.work),GetTickCount64());
        inputStyle(owner);
        return;
    }
    menu.paint(settings,GetTickCount64());
}

LRESULT CALLBACK bubbleProc(HWND w,UINT msg,WPARAM wp,LPARAM lp) {
    HWND owner=GetWindow(w,GW_OWNER);
    switch (msg) {
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case WM_SETCURSOR: {
        POINT p{};
        GetCursorPos(&p); ScreenToClient(w,&p);
        bool over=menu.at(p.x/menu.unit,p.y/menu.unit)>=0;
        SetCursor(LoadCursor(nullptr,over?IDC_HAND:IDC_ARROW));
        return TRUE;
    }
    case WM_LBUTTONDOWN:
        pressedItem=menu.at(short(LOWORD(lp))/menu.unit,short(HIWORD(lp))/menu.unit);
        if (pressedItem>=0) SetCapture(w);
        return 0;
    case WM_LBUTTONUP: {
        int item=menu.at(short(LOWORD(lp))/menu.unit,short(HIWORD(lp))/menu.unit);
        int pressed=pressedItem;
        if (GetCapture()==w) ReleaseCapture();
        pressedItem=BubbleMenu::None;
        if (item==pressed) selectItem(owner,item);
        return 0;
    }
    case WM_CANCELMODE: case WM_CAPTURECHANGED: pressedItem=BubbleMenu::None; return 0;
    case WM_RBUTTONDOWN: case WM_CLOSE: closeMenu(owner); return 0;
    }
    return DefWindowProcW(w,msg,wp,lp);
}

bool createMenu(HINSTANCE instance,HWND owner) {
    WNDCLASSW wc{};
    wc.hInstance=instance; wc.lpfnWndProc=bubbleProc; wc.lpszClassName=L"TaskbarRaptor.Bubble";
    if (!RegisterClassW(&wc)) return false;
    menu.hwnd=CreateWindowExW(WS_EX_LAYERED|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW|WS_EX_TOPMOST,
        wc.lpszClassName,nullptr,WS_POPUP,0,0,1,1,owner,nullptr,instance,nullptr);
    tray.shellRestart=RegisterWindowMessageW(L"TaskbarCreated");
    return menu.hwnd!=nullptr;
}
