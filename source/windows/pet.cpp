#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#define NTDDI_VERSION 0x0A00000C
#include <windows.h>
#include <shellapi.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include "pixels.h"
#include "contact.h"
#include "settings.h"
#include "bubble_menu.h"

namespace {
constexpr wchar_t windowClass[] = L"TaskbarRaptor.1D379342";
constexpr UINT refresh = WM_APP+1;
constexpr int maxClips = FirstPath+32, maxFrames = 360;
struct Frame {
    float dx, phase, pivot;
    uint8_t rootX, rootY;
    const uint8_t* lids;
    const uint8_t* rows;
};
struct Clip {
    int fps, gait, cut, count;
    Frame frame[maxFrames];
    double pace(int i) const {
        return i+1<count?(frame[i+1].dx-frame[i].dx)*fps:0.;
    }
    double length() const { return frame[count-1].dx; }
};
Clip clips[maxClips];
int clipCount=0;

// Only index mapped sprite rows. Branches of a gait share all pre-braking frames.
bool loadClips(HINSTANCE instance) {
    HRSRC res=FindResource(instance,MAKEINTRESOURCE(101),RT_RCDATA);
    if (!res) return false;
    auto p=static_cast<const uint8_t*>(LockResource(LoadResource(instance,res)));
    if (!p) return false;
    auto end=p+SizeofResource(instance,res);
    auto word=[&]() {
        int n=-1;
        if (end-p>=4) { std::memcpy(&n,p,4); p+=4; }
        return n;
    };
    if (word()!=int(signature)) return false;
    while (int fps=word()) {
        if (fps<1 || fps>60 || clipCount>=maxClips) return false;
        auto& c=clips[clipCount];
        c.fps=fps; c.gait=word(); c.cut=word(); c.count=word();
        if (c.count<1 || c.count>maxFrames || c.gait<0 || c.gait>Sprint ||
            c.cut<0 || c.cut>=c.count || (clipCount<FirstPath)!=(c.gait==Still)) return false;
        int shared=0;
        if (clipCount && clips[clipCount-1].gait==c.gait) {
            auto& prev=clips[clipCount-1];
            shared=prev.cut;
            if (shared>c.cut) return false;
            std::copy_n(prev.frame,shared,c.frame);
        }
        for (int i=shared;i<c.count;++i) {
            auto& f=c.frame[i];
            if (end-p<15) return false;
            std::memcpy(&f.dx,p,4); p+=4;
            std::memcpy(&f.phase,p,4); p+=4;
            std::memcpy(&f.pivot,p,4); p+=4;
            f.rootX=*p++; f.rootY=*p++;
            if (f.rootX>=W || f.rootY>=H) return false;
            f.lids=p;
            int edits=*p++;
            if (end-p<3*edits) return false;
            for (int j=0;j<edits;++j,p+=3)
                if (p[0]>=W || p[1]>=H || p[2]>Spark) return false;
            if (!std::isfinite(f.pivot) || std::abs(f.pivot)>W/2) return false;
            if (!(f.phase>=0 && f.phase<=1)) return false;
            if (!std::isfinite(f.dx) || std::abs(f.dx)>2000) return false;
            f.rows=p;
            for (int y=0;y<H;++y) {
                if (end-p<2 || p[0]+p[1]>W || end-p<2+p[1]) return false;
                p+=2+p[1];
            }
        }
        if (c.gait && c.length()<=0) return false;
        ++clipCount;
    }
    if (p!=end || clipCount<=FirstPath || clips[clipCount-1].gait!=Sprint) return false;
    if (clips[Jump].count!=48 || clips[Emerge].count!=48 || clips[HeadIcon].count!=1 ||
        clips[Gaze].count!=yawCount*pitchCount || clips[Stand].count!=5*clips[Stand].fps ||
        clips[Bubble].count!=clips[Asleep].count || clips[Bubble].fps!=clips[Asleep].fps) return false;
    for (int i=WatchBody;i<Turn;++i) {
        if (i==Gaze || (i>=Jump && i<=Stand)) continue;
        const Clip& base=clips[i>=StandBody?Stand:i>=SleepStroke?Asleep:Idle];
        if (clips[i].count!=base.count || clips[i].fps!=base.fps) return false;
    }
    return true;
}

// Choose by the measured travel of each baked approach, including braking distance.
int closest(int gait, double distance) {
    int best=-1;
    for (int i=FirstPath;i<clipCount;++i) {
        const auto& c=clips[i];
        if (c.gait!=gait) continue;
        if (best<0 || std::abs(c.length()-distance)<std::abs(clips[best].length()-distance)) best=i;
    }
    return best;
}

struct Canvas {
    HDC dc=nullptr;
    HBITMAP bmp=nullptr;
    HGDIOBJ stock=nullptr;
    uint32_t *pixels=nullptr;
    double scale=0;
    int edge[W+1]{};
    void release() {
        if (stock) SelectObject(dc,stock);
        if (bmp) DeleteObject(bmp);
        if (dc) DeleteDC(dc);
        stock=nullptr; bmp=nullptr; dc=nullptr; scale=0;
    }
    ~Canvas() { release(); }
    bool resize(double s) {
        if (scale==s) return true;
        BITMAPINFO info{};
        info.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth=LONG(W*s);
        info.bmiHeader.biHeight=-LONG(H*s);
        info.bmiHeader.biPlanes=1;
        info.bmiHeader.biBitCount=32;
        info.bmiHeader.biCompression=BI_RGB;
        HDC next=CreateCompatibleDC(nullptr);
        if (!next) return false;
        void *buffer=nullptr;
        HBITMAP bitmap=CreateDIBSection(next,&info,DIB_RGB_COLORS,&buffer,nullptr,0);
        HGDIOBJ old=bitmap?SelectObject(next,bitmap):nullptr;
        if (!old) {
            if (bitmap) DeleteObject(bitmap);
            DeleteDC(next);
            return false;
        }
        release();
        dc=next; bmp=bitmap; stock=old;
        pixels=static_cast<uint32_t*>(buffer);
        scale=s;
        // Nearest neighbour even when 1.5x falls between two device pixels.
        for (int i=0;i<=W;++i) edge[i]=int(std::ceil(i*s));
        return true;
    }
    // The single layered window uses its own alpha for native hit testing.
    // Keep a two-pixel margin around thin tail feathers and the moving head.
    uint8_t image[H][W]{};
    bool hit[H][W]{};
    POINT screen{};
    int direction=1;
    bool contains(POINT point,int extra=0) const {
        int dx=point.x-screen.x, dy=point.y-screen.y;
        if (dx<0 || dy<0 || dx>=W*scale || dy>=H*scale) return false;
        int x=int(dx/scale), y=int(dy/scale);
        if (direction<0) x=W-1-x;
        for (int j=std::max(0,y-extra);j<=std::min(H-1,y+extra);++j)
            for (int i=std::max(0,x-extra);i<=std::min(W-1,x+extra);++i)
                if (hit[j][i]) return true;
        return false;
    }
    void layer(const Frame& f,int ox,int oy,bool shut,bool overlay) {
        const uint8_t* p=f.rows;
        for (int y=0;y<H;++y) {
            int start=*p++ + ox, count=*p++;
            int row=y+oy;
            for (int i=0;i<count;++i) {
                int x=start+i;
                uint8_t ink=*p++;
                if (ink==Clear || x<0 || x>=W || row<0 || row>=H) continue;
                if (overlay && image[row][x]) {
                    if (ink==BubbleBody) continue;
                    // Blend the two feather values across the shoulder, before
                    // outlining. Leave the face and its painted lines intact.
                    int body=image[row][x];
                    if (ink>=Shadow && ink<=Sun && body>=Shadow && body<=Sun && y>=f.rootY-5) {
                        int w=std::clamp(5+(f.rootY-y)+(x-ox-f.rootX),0,10);
                        ink=uint8_t((body*(10-w)+ink*w+5)/10);
                    }
                }
                image[row][x]=ink;
            }
        }
        if (shut) {
            const uint8_t* patch=f.lids+1;
            for (int i=0;i<*f.lids;++i,patch+=3) {
                int x=patch[0]+ox, y=patch[1]+oy;
                if (x>=0 && x<W && y>=0 && y<H) image[y][x]=patch[2];
            }
        }
    }
    bool paint(HWND hwnd,const Frame& f,int facing,POINT pos,const Frame* head,bool shut,
               const Frame* bubble) {
        screen=pos;
        direction=facing;
        std::memset(image,0,sizeof(image));
        std::memset(hit,0,sizeof(hit));
        layer(f,0,0,shut,false);
        if (head) {
            layer(*head,f.rootX-head->rootX,f.rootY-head->rootY,shut,true);
            uint8_t raw[H][W];
            std::memcpy(raw,image,sizeof(raw));
            for (int y=0;y<H;++y) for (int x=0;x<W;++x) image[y][x]=contour(raw,x,y);
        }
        if (bubble) layer(*bubble,0,0,false,true);
        SIZE size{edge[W],edge[H]};
        for (int y=0;y<H;++y) {
            int x=0;
            while (x<W) {
                if (!image[y][x] || image[y][x]>Glint) { ++x; continue; }
                int start=x;
                while (x<W && image[y][x] && image[y][x]<=Glint) ++x;
                for (int j=std::max(0,y-2);j<=std::min(H-1,y+2);++j)
                    std::fill(hit[j]+std::max(0,start-2),hit[j]+std::min(W,x+2),true);
            }
        }
        const int stride=edge[W];
        for (int y=0;y<H;++y) {
            auto row=pixels+edge[y]*stride;
            for (int x=0;x<W;++x) {
                int col=facing==1?x:W-1-x;
                auto ink=image[y][x];
                auto color=ink?palette[ink]:(hit[y][x]?0x01000000u:0u);
                std::fill(row+edge[col],row+edge[col+1],color);
            }
            for (int j=1;j<edge[y+1]-edge[y];++j)
                std::memcpy(row+j*stride,row,stride*sizeof(uint32_t));
        }
        POINT origin{};
        BLENDFUNCTION alpha{AC_SRC_OVER,0,255,AC_SRC_ALPHA};
        return UpdateLayeredWindow(hwnd,nullptr,&pos,&size,dc,&origin,0,&alpha,ULW_ALPHA);
    }
};

struct Pet {
    Canvas surface;
    Contact contact;
    int facing=1, loops=1, index=0, state=Idle, offset=0;
    int touchedWakeFrame=-1;
    bool first=true, pending=false, rewind=false;
    bool homing=false, atHome=false;
    POINT nest{};
    bool inTransit() const { return homing || state==Emerge; }
    bool turning() const { return state>=Turn && state<FirstPath; }
    bool canWatch() const { return !pending && (state==Stand || state==Idle); }
    // Pause the decision to lie down or fall asleep, not the breathing loop.
    struct Attention {
        bool held=false;
        ULONGLONG since=0, paused=0;
        void sync(ULONGLONG now,bool active) {
            if (active==held) return;
            if (active) since=now;
            else paused+=now-since;
            held=active;
        }
    } attention;
    void press(ULONGLONG now) {
        contact.press(now);
        if (canWatch()) attention.sync(now,true);
    }
    double turnScale=1;
    ULONGLONG start=0;
    RECT work{};
    // Screen-space origin of this motion, independent of the sprite framing.
    double x=0, goal=0, landing=0, distance0=0;
    unsigned seed=GetTickCount() | 1u;
    unsigned pick(unsigned n) {
        seed^=seed<<13; seed^=seed>>17; seed^=seed<<5;
        return seed%n;
    }
    double margin() const { return std::min(double(work.right-work.left)/2,
                                           double((W/2+hipOffset)*surface.scale)); }
    double limit(double candidate) const {
        return std::clamp(candidate,work.left+margin(),work.right-margin());
    }
    bool layout(int halves=2) {
        MONITORINFO mi{};
        mi.cbSize=sizeof(mi);
        if (!GetMonitorInfo(MonitorFromPoint(POINT{0,0},MONITOR_DEFAULTTOPRIMARY),&mi)) return false;
        RECT old=work;
        int width=mi.rcWork.right-mi.rcWork.left, height=mi.rcWork.bottom-mi.rcWork.top;
        if (width<W || height<H) return false;
        int base=std::clamp((width+640)/1280,1,4);
        double scale=.5*std::min({base*halves,2*width/W,2*height/H});
        double oldScale=surface.scale;
        if (!surface.resize(scale)) return false;
        if (turning() && oldScale>0) turnScale*=oldScale/scale;
        work=mi.rcWork;
        auto remap=[&](double v) {
            double fraction=old.right>old.left?(v-old.left)/(old.right-old.left):.36;
            return limit(work.left+fraction*width);
        };
        x=remap(x); goal=remap(goal); landing=remap(landing);
        return true;
    }
    int gaitFor(double distance) const {
        if (distance*surface.scale >= .70*(work.right-work.left)) return Sprint;
        return distance<5.25*PPM?Walk:Run;
    }
    double turnX(int frame) const {
        double travel=clips[state].frame[frame].dx-distance0;
        return limit(x+(rewind?-1:1)*facing*surface.scale*turnScale*travel);
    }
    void beginTurn(double speed) {
        // Match the velocity of the old stride. Use the closest planted-foot
        // pose and adjust only the residual difference in horizontal travel.
        rewind=false;
        distance0=0;
        turnScale=1;
        state=Turn;
        if (speed<1) return;
        state=MovingTurn;
        for (int i=MovingTurn+1;i<FirstPath;++i) {
            if (std::abs(clips[i].pace(0)-speed)<std::abs(clips[state].pace(0)-speed)) state=i;
        }
        const auto& turn=clips[state];
        double peak=0;
        for (int i=0;i<turn.count;++i) peak=std::max(peak,double(turn.frame[i].dx));
        double room=std::abs(limit(x+facing*double(work.right-work.left))-x)/surface.scale;
        turnScale=std::min(speed/turn.pace(0),room/peak);
    }
    double currentX() const {
        if (turning()) return turnX(index);
        if (state<FirstPath) return x;
        auto& c=clips[state];
        double u=(c.frame[index].dx-distance0)/std::max(.001,c.length()-distance0);
        return x+(landing-x)*std::clamp(u,0.,1.);
    }
    void wander() {
        unsigned choice=first?0:pick(100);
        double screen=(work.right-work.left)/double(surface.scale);
        double distance=choice<50?(1.6+pick(350)*.01)*PPM:
                        (choice<96?std::min((5.6+pick(1240)*.01)*PPM,screen*.63):screen*.81);
        int dir=!first && pick(100)<42?-facing:facing;
        double step=distance*surface.scale;
        goal=limit(x+dir*step);
        double other=limit(x-dir*step);
        if (std::abs(other-x)>std::abs(goal-x)+1) goal=other;
        first=false;
        pending=true;
    }
    // Match an entry inside a moving stride, including the old clip's braking interval.
    // Score remaining travel, projected speed and which foot is supporting the body.
    void continueForward(double speed, double phase) {
        loops=1;
        double distance=std::abs(goal-x)/surface.scale;
        if (homing && distance<.20*PPM) {
            pending=false; state=Stand; index=offset=0;
            return;
        }
        int gait=homing?Run:gaitFor(distance);
        int path=closest(gait,distance), entry=0;
        double best=1e9;
        if (speed>1 && distance>0) {
            for (int i=FirstPath;i<clipCount;++i) {
                const Clip& c=clips[i];
                // A faster approach may already be decelerating into the desired gait.
                if (c.gait<gait || (c.gait==Sprint && gait!=Sprint)) continue;
                for (int j=0;j+1<c.count;++j) {
                    if (c.gait!=gait && j<c.cut) continue;
                    double remain=c.length()-c.frame[j].dx;
                    double pace=c.pace(j);
                    if (remain<.01 || pace<1) continue;
                    double ratio=distance/remain;
                    double diff=std::abs(c.frame[j].phase-phase);
                    double cost=10*std::abs(std::log(ratio))
                        + 3*std::abs(std::log((pace*ratio+8)/(speed+8)))
                        + 6*std::min(diff,1.-diff) + (c.gait==gait?0.:1.5);
                    if (cost<best) { best=cost; path=i; entry=j; }
                }
            }
        }
        pending=false;
        landing=goal;
        state=path;
        index=offset=entry;
        distance0=clips[path].frame[entry].dx;
    }
    void leaveStand() {
        if (std::abs(goal-x)<.20*PPM*surface.scale) { pending=false; state=Stand; }
        else if ((goal-x)*facing<0) beginTurn(0);
        else continueForward(0,0);
    }
    void request(double target, ULONGLONG now) {
        if ((state==Asleep && !homing) || contact.down || atHome || state==Jump || state==Emerge) return;
        contact={};
        attention={};
        goal=limit(target);
        pending=true;
        first=false;
        if (state==Asleep) {
            state=Wake; loops=1; index=offset=0; start=now;
        } else if (state>=FirstPath) {
            const Clip& c=clips[state];
            double phase=c.frame[index].phase;
            double speed=c.pace(index)*std::abs(landing-x)/
                         (surface.scale*std::max(.001,c.length()-distance0));
            x=currentX();
            start=now;
            index=offset=0;
            if ((goal-x)*facing<0) {
                beginTurn(speed);
            } else {
                continueForward(speed,phase);
            }
        } else if (turning()) {
            // A second reversal follows the current turn back from exactly this pose.
            double here=currentX();
            bool back=(goal-here)*facing>0;
            if (back!=rewind) {
                // Reverse the poses but preserve the signed horizontal velocity.
                x=here;
                distance0=clips[state].frame[index].dx;
                rewind=back;
                offset=index;
                start=now;
            }
        } else if (state==Stand) {
            start=now;
            index=offset=0;
            leaveStand();
        } else if (state==Lie) {
            // The new command arrived after landing but before fully settling.
            double folded=std::min(1.,index/25.);
            state=Rise;
            offset=index=int(std::lround((1.-.86*folded)*(clips[Rise].count-1)));
            start=now;
        } else if (state==Idle || state==Nod) {
            offset=index;
            start=now;
            loops=1;
        }
    }
    void goHome(POINT target,ULONGLONG now) {
        nest=target;
        homing=true;
        contact={};
        int dir=target.x>=(work.left+work.right)/2?1:-1;
        double launch=limit(target.x-dir*clips[Jump].length()*surface.scale);
        if (std::abs(launch-currentX())<.65*PPM*surface.scale) launch=currentX();
        request(launch,now);
    }
    void beginJump(ULONGLONG now) {
        if (!homing || state!=Stand) return;
        pending=false; loops=1; index=offset=0; start=now;
        if ((nest.x-x)*facing<-4*surface.scale) {
            goal=x;
            beginTurn(0);
        } else state=Jump;
    }
    void recall(ULONGLONG now) {
        bool emerge=atHome;
        if (emerge) {
            facing=nest.x>=(work.left+work.right)/2?-1:1;
            x=limit(nest.x+facing*clips[Emerge].length()*surface.scale);
        } else x=limit(currentX());
        landing=goal=x;
        atHome=homing=pending=rewind=false;
        touchedWakeFrame=-1;
        contact={}; attention={};
        state=emerge?Emerge:Stand; loops=1; offset=index=0; start=now;
    }
    void next() {
        if ((canWatch() || state==Asleep) && contact.engaged()) return;
        if (--loops>0) return;
        loops=1;
        attention={};
        contact.gaze=-1;
        contact.nearby=false;
        if (turning()) {
            const Clip& turn=clips[state];
            int last=rewind?0:turn.count-1;
            x=turnX(last);
            double phase=turn.frame[last].phase;
            double speed=state==Turn?1.14*PPM:
                         std::abs(turn.pace(rewind?0:last-1))*turnScale;
            if (!rewind) {
                facing=-facing;
                phase=std::fmod(phase+.5,1.);
            }
            rewind=false;
            if (std::abs(goal-x)<surface.scale) { pending=false; state=Stand; }
            else if ((goal-x)*facing<0) beginTurn(speed);
            else continueForward(speed,phase);
            return;
        }
        switch (state) {
        case Idle: state=pending?Rise:Nod; break;
        case Nod:
            if (pending) state=Wake;
            else { state=Asleep; loops=first?2:3+int(pick(6)); }
            break;
        case Asleep: state=Wake; break;
        case Wake:
            if (touchedWakeFrame>=0) {
                touchedWakeFrame=-1;
                if (!pending) { state=Idle; break; }
            }
            if (!pending) wander();
            state=Rise;
            break;
        case Rise: leaveStand(); break;
        case Stand: state=Lie; break;
        case Jump: atHome=true; homing=false; state=Stand; break;
        case Emerge: state=Stand; break;
        case Lie:
            state=Idle;
            loops=1+int(pick(3));
            break;
        default:
            x=landing;
            state=Stand;
        }
    }
    UINT step(ULONGLONG now) {
        beginJump(now);
        int rate=clips[state].fps;
        int end=clips[state].count;
        if (pending && state==Idle) {
            // The head is close to neutral every two seconds of the idle loop.
            rate=32; end=std::min(end,((offset/16)+1)*16);
        }
        if (pending && state==Nod) rate=36;
        ULONGLONG elapsed=now-start;
        int count=rewind?offset+1:end-offset;
        if (canWatch()) {
            attention.sync(now,contact.engaged());
            ULONGLONG period=1000ull*count/rate;
            if (attention.held || elapsed<attention.paused+period*loops) {
                elapsed%=period;
            } else {
                loops=1;
                elapsed=period;
            }
        }
        if (elapsed*rate>=1000ull*count) {
            // Finish the current motion, but don't start a different action
            // under the hand. Sleep keeps breathing and has its own wake rule.
            if (state!=Asleep && contact.engaged()) {
                index=rewind?0:end-1;
                return 40;
            }
            offset=0; next(); start=now; elapsed=0;
            beginJump(now);
            rate=clips[state].fps;
        }
        int n=int(elapsed*rate/1000);
        index=rewind?offset-n:offset+n;
        int remaining=((n+1)*1000+rate-1)/rate-int(elapsed);
        if (canWatch() && !attention.held) {
            ULONGLONG due=start+attention.paused+1000ull*clips[state].count*loops/clips[state].fps;
            if (due>now && due-now<ULONGLONG(remaining)) remaining=int(due-now);
        }
        return UINT(std::max(10,remaining));
    }
    const Frame& displayed() const {
        // Ease the nuzzle out over the first closed-eye frames of waking.
        if (state==Wake && touchedWakeFrame>=0 && index<4)
            return clips[SleepStroke+levels-1-index].frame[touchedWakeFrame];
        return clips[contact.pose(state)].frame[index];
    }
    const Frame* puff() const {
        if (state==Asleep) return &clips[Bubble].frame[index];
        // Finish an exhaled bubble independently of the unfolding neck.
        const int count=clips[Bubble].count;
        if (state!=Wake || touchedWakeFrame<count/4) return nullptr;
        int span=std::max(clips[Bubble].fps*2,count-touchedWakeFrame);
        int i=touchedWakeFrame+index*span/clips[Wake].count;
        return i<count?&clips[Bubble].frame[i]:nullptr;
    }
    bool wakeOnTouch(ULONGLONG now) {
        if (state!=Asleep || !contact.down || now-contact.pressedAt<2000) return false;
        touchedWakeFrame=index;
        contact={};
        state=Wake;
        index=offset=0;
        loops=1;
        start=now;
        return true;
    }
    POINT origin(const Frame& f) const {
        double left=currentX()-(W/2+facing*f.pivot)*surface.scale;
        left=std::clamp(left,double(work.left),double(work.right-W*surface.scale));
        return {LONG(std::lround(left)),work.bottom-surface.edge[H]};
    }
    bool sample(ULONGLONG now,POINT mouse) {
        if (wakeOnTouch(now)) return true;
        double dx=(mouse.x-x)*facing/surface.scale-34.;
        double dy=double(work.bottom-mouse.y)/surface.scale-(state==Stand?45.:20.);
        bool changed=contact.update(now,state,canWatch(),dx,dy,index);
        if (canWatch()) attention.sync(now,contact.engaged());
        return changed;
    }
    bool show(HWND hwnd) {
        const auto& f=displayed();
        if (state==Jump || state==Emerge) {
            // Anchor the entry/exit section to the icon. Only correct the
            // launch/landing offset while the whole animal is clear of it.
            bool out=state==Emerge;
            double u=std::clamp(out?(f.phase-.32)/.37:(.53-f.phase)/.38,0.,1.);
            double away=u*u*(3.-2.*u);
            double s=surface.scale, span=clips[state].length();
            double along=facing*s*(f.dx-(out?0.:span));
            double adjust=x-nest.x+(out?-1:1)*facing*s*span;
            double px=nest.x+along+away*adjust;
            double base=nest.y+away*(work.bottom-nest.y);
            POINT pos{LONG(std::lround(px-(W/2+facing*f.pivot)*s)),
                      LONG(std::lround(base-H*s))};
            return surface.paint(hwnd,f,facing,pos,nullptr,false,nullptr);
        }
        const Frame* head=bodyLayer(contact.pose(state))?&clips[Gaze].frame[contact.gaze]:nullptr;
        bool shut=contact.level>=2 || (head && !*clips[state].frame[index].lids);
        return surface.paint(hwnd,f,facing,origin(f),head,shut,puff());
    }
};
Pet pet;

void releasePet(HWND hwnd) {
    pet.contact.release();
    if (GetCapture()==hwnd) ReleaseCapture();
}

#include "desktop.h"

bool samplePointer(HWND hwnd) {
    if (!pet.canWatch() && !pet.contact.level) return false;
    POINT p{};
    if (transparent || !GetCursorPos(&p)) { releasePet(hwnd); p={pet.work.left,pet.work.top}; }
    if (pet.contact.down && !pet.surface.contains(p,9)) releasePet(hwnd);
    ULONGLONG now=GetTickCount64();
    if (pet.contact.down && !(GetAsyncKeyState(VK_LBUTTON)&0x8000)) {
        bool woke=pet.wakeOnTouch(now);
        releasePet(hwnd);
        if (woke) return true;
    }
    bool changed=pet.sample(now,p);
    if (!pet.contact.down && GetCapture()==hwnd) ReleaseCapture();
    return changed;
}

bool redrawContact(HWND hwnd) {
    // Switching out of the 6 Hz sleep loop between timer ticks must not
    // skip the first few frames of the 20 Hz wake transition.
    if (pet.state==Wake && pet.touchedWakeFrame>=0 && !pet.index &&
        !SetTimer(hwnd,1,1000/clips[Wake].fps,nullptr)) return false;
    return pet.show(hwnd);
}

// Alt-click continues to work anywhere on the primary desktop while awake.
void pollTarget() {
    static bool down=false;
    bool pressed=(GetAsyncKeyState(VK_MENU)&0x8000) && (GetAsyncKeyState(VK_LBUTTON)&0x8000);
    if (pressed && !down) {
        POINT point{};
        if (GetCursorPos(&point) && MonitorFromPoint(point,MONITOR_DEFAULTTONULL)==
                MonitorFromPoint(POINT{0,0},MONITOR_DEFAULTTOPRIMARY))
            pet.request(point.x,GetTickCount64());
    }
    down=pressed;
}

LRESULT CALLBACK proc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg && msg==tray.shellRestart && (pet.atHome || pet.homing)) {
        tray.installed=false;
        if (!tray.add(w)) summon(w);
        else pet.nest=tray.target(pet.work);
        return 0;
    }
    switch (msg) {
    case Nest::callback:
        if (lp==WM_LBUTTONUP || lp==NIN_SELECT || lp==NIN_KEYSELECT) summon(w,lp==WM_LBUTTONUP);
        return 0;
    case WM_NCHITTEST: {
        POINT p{short(LOWORD(lp)),short(HIWORD(lp))};
        return !transparent && pet.surface.contains(p)?HTCLIENT:HTTRANSPARENT;
    }
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case WM_RBUTTONDOWN:
        if (menu.open) closeMenu(w);
        else if (!transparent) openMenu(w);
        return 0;
    case WM_RBUTTONUP: return 0;
    case WM_LBUTTONDOWN:
        if (menu.open) { closeMenu(w); return 0; }
        if (transparent) return 0;
        if (!(GetAsyncKeyState(VK_MENU)&0x8000)) {
            pet.press(GetTickCount64());
            SetCapture(w);
            if (!pet.show(w)) DestroyWindow(w);
        }
        return 0;
    case WM_LBUTTONUP:
        if (pet.wakeOnTouch(GetTickCount64()) && !redrawContact(w)) DestroyWindow(w);
        releasePet(w); return 0;
    case WM_CANCELMODE:
        releasePet(w); return 0;
    case WM_CAPTURECHANGED:
        pet.contact.release(); return 0;
    case WM_SETTINGCHANGE: case WM_DISPLAYCHANGE: case WM_DPICHANGED:
        PostMessage(w,refresh,0,0); return 0;
    case refresh:
        closeMenu(w);
        if (!pet.layout(settings.halves)) DestroyWindow(w);
        else if (!pet.atHome && !fullscreenHidden && !pet.show(w)) DestroyWindow(w);
        return 0;
    case WM_TIMER: {
        if (pet.atHome) return 0;
        if (wp==3) { watchFullscreen(w); return 0; }
        if (fullscreenHidden) return 0;
        if (menu.open) {
            if (wp==2) tickMenu(w);
            return 0;
        }
        if (wp==2) {
            if (pet.inTransit()) return 0;
            inputStyle(w);
            pollTarget();
            if (samplePointer(w) && !redrawContact(w)) DestroyWindow(w);
            return 0;
        }
        bool jumping=pet.state==Jump;
        UINT wait=pet.step(GetTickCount64());
        if (pet.atHome) {
            KillTimer(w,1); KillTimer(w,2); KillTimer(w,3);
            ShowWindow(w,SW_HIDE);
            return 0;
        }
        if (pet.state==Jump && !jumping) {
            pet.nest=tray.target(pet.work);
            SetWindowPos(w,HWND_TOPMOST,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE);
        }
        if (!pet.show(w) || !SetTimer(w,1,wait,nullptr)) DestroyWindow(w);
        return 0;
    }
    case WM_CLOSE: DestroyWindow(w); return 0;
    case WM_DESTROY:
        tray.remove();
        KillTimer(w,1); KillTimer(w,2); KillTimer(w,3); PostQuitMessage(0); return 0;
    }
    return DefWindowProc(w,msg,wp,lp);
}

// Exercise actual sprite coverage and gaze selection without moving the
// system pointer, taking capture or sending any clicks to the desktop.
int checkContact(HWND hwnd) {
    if (GetClassLongPtr(hwnd,GCLP_HCURSOR)!=reinterpret_cast<ULONG_PTR>(LoadCursor(nullptr,IDC_HAND)))
        return 36;
    Pet p;
    if (!p.surface.resize(2)) return 37;
    p.work={0,0,2560,1440};
    p.x=1280;
    for (int dir: {-1,1}) {
        p.facing=dir; p.state=Idle; p.contact={};
        auto point=[&](int dx,int dy) -> POINT {
            return {1280+dir*2*(34+dx),1440-2*((p.state==Stand?45:20)+dy)};
        };
        if (!p.show(hwnd)) return 38;
        auto& s=p.surface;
        if (s.contains(s.screen)) return 39;
        // Tail, back and head must all receive the same gesture.
        for (int x: {42,101,140}) {
            bool found=false;
            for (int y=0;y<H;++y) if (s.image[y][x]) {
                POINT q{s.screen.x+2*(dir>0?x:W-1-x),s.screen.y+2*y};
                if (!s.contains(q)) return 40;
                found=true;
            }
            if (!found) return 41;
        }
        ULONGLONG t=0;
        auto aim=[&](int dx,int dy) {
            for (int i=0;i<30;++i) p.sample(t+=25,point(dx,dy));
            return p.contact.gaze;
        };
        int front=aim(55,0);
        if (p.contact.pose(Idle)!=WatchBody) return 52;
        int back=aim(-90,0);
        if (p.contact.pose(Idle)!=WatchBody+bends-1 ||
            p.displayed().rootY+2>clips[WatchBody].frame[p.index].rootY) return 53;
        int above=aim(0,55), below=aim(0,-18);
        if (front<0 || back%yawCount-front%yawCount<14 ||
            above/yawCount-below/yawCount<10) return 42;
        if (!p.show(hwnd) || aim(0,140)!=-1) return 43;
        p.state=Stand;
        int up=aim(0,55), right=aim(50,0), down=aim(0,-25), left=aim(-80,0);
        if (up<0 || right<0 || down<0 || left<0 || up/yawCount-down/yawCount<10 ||
            left%yawCount-right%yawCount<14 || p.contact.pose(Stand)!=StandBody+bends-1 ||
            !p.show(hwnd)) return 67;
        for (int state: {Idle,Asleep}) {
            p.state=state; p.contact={};
            bool sleeping=state==Asleep;
            if (sleeping && aim(0,40)!=-1) return 44;
            p.contact.press(t);
            if (!p.contact.level || !p.show(hwnd)) return 45;
            p.contact.release(); // even a press shorter than a timer tick reacts
            p.sample(t+=25,point(-60,0));
            if (!p.contact.level || (sleeping && p.contact.gaze>=0)) return 46;
            if (!p.show(hwnd)) return 47;
            p.contact.press(t);
            for (int i=0;i<30;++i) p.sample(t+=25,point(-60,0));
            p.next();
            if (p.state!=state || p.contact.level!=levels) return 48;
            p.contact.release();
            if (aim(0,150)!=-1 || p.contact.level) return 49;
        }
    }
    p.request(350,30000);
    if (p.state!=Asleep || p.pending) return 50;
    for (int state: {Idle,Stand}) {
        p.state=state;
        for (int i=0;i<clips[Gaze].count;++i) {
            p.contact.gaze=i;
            auto& head=clips[Gaze].frame[i];
            if (!*head.lids || !p.show(hwnd)) return 51;
            for (auto ink:p.surface.image[0]) if (ink) return 68;
            // At the neck joint a real outline borders the background. The
            // only exposed neighbour at a concave corner may be diagonal.
            if (i%yawCount>=16) {
                const Frame& f=p.displayed();
                auto& im=p.surface.image;
                for (int y=f.rootY-7;y<=f.rootY+4;++y)
                    for (int x=f.rootX-7;x<=f.rootX+7;++x)
                        if (im[y][x]==Outline && im[y-1][x] && im[y+1][x] &&
                            im[y][x-1] && im[y][x+1] && im[y-1][x-1] &&
                            im[y-1][x+1] && im[y+1][x-1] && im[y+1][x+1]) return 69;
            }
        }
    }
    return 0;
}

int checkRest(HWND hwnd) {
    Pet p;
    if (!p.surface.resize(2)) return 54;
    p.work={0,0,2560,1440};
    p.x=1280; p.goal=1500;
    p.continueForward(0,0);
    p.next();
    if (p.state!=Stand || p.currentX()!=1500 || p.pending) return 55;
    p.step(4999);
    if (p.state!=Stand || p.index!=clips[Stand].count-1) return 56;
    p.step(5000);
    if (p.state!=Lie || p.index!=0 || !p.show(hwnd)) return 57;
    for (int dir: {-1,1}) {
        p.state=Stand; p.index=15;
        p.request(p.x+200*dir,4000);
        if (p.index || (dir<0?p.state!=Turn:p.state<FirstPath)) return 58;
    }
    p.state=Asleep; p.index=14; p.loops=2; p.start=5000;
    POINT mouse{1500,1420};
    const Frame* bubble=p.puff();
    if (!bubble || !p.show(hwnd)) return 59;
    auto& pixels=p.surface.image;
    int edgeX=-1,edgeY=-1;
    for (int y=0;y<H;++y) for (int x=0;x<W;++x)
        if (pixels[y][x]==Spark) { edgeX=x; edgeY=y; }
    if (edgeX<0) return 60;
    p.contact.press(5000);
    p.sample(6999,mouse);
    if (p.state!=Asleep || p.puff()!=bubble || !p.show(hwnd) ||
        pixels[edgeY][edgeX]!=Spark) return 61;
    p.contact.release();
    p.contact.press(7100);
    p.sample(8000,mouse);
    if (p.state!=Asleep) return 62;
    p.sample(9100,mouse);
    if (p.state!=Wake || p.puff()!=bubble || p.contact.level || p.pending) return 63;
    if (!p.show(hwnd)) return 64;
    p.step(10100);
    if (p.state!=Wake || p.puff()==bubble || !p.show(hwnd)) return 65;
    p.step(11100);
    if (p.state!=Idle || p.puff() || p.pending || p.x!=1500) return 66;
    return 0;
}

int checkAttention() {
    for (int state: {Stand,Idle}) {
        Pet p;
        if (!p.surface.resize(2)) return 70;
        p.work={0,0,2560,1440};
        p.x=1280;
        p.state=state;
        int duration=state==Stand?5000:8000;
        int begin=duration-1250;
        POINT nearHead{1370,1370}, away{200,200};
        p.step(begin);
        bool looped=false;
        for (int t=begin;t<begin+18000;t+=25) {
            if (t==begin+9500) p.press(t);
            p.sample(t,nearHead);
            int previous=p.index;
            p.step(t);
            if (p.state!=state || p.contact.gaze<0 || !p.attention.held) return 71;
            if (p.index<previous) looped=true;
        }
        if (!looped) return 72;
        p.contact.release();
        int end=begin+18000;
        while (p.attention.held && end<begin+20000) {
            p.sample(end,away);
            p.step(end);
            end+=25;
        }
        if (p.attention.held || p.state!=state || p.attention.paused!=ULONGLONG(end-25-begin))
            return 73;
        p.step(end-25+1249);
        if (p.state!=state) return 74;
        p.step(end-25+1250);
        if (p.state!=(state==Stand?Lie:Nod)) return 75;
    }
    return 0;
}

// Exercise the real pixel buffers and controls without adding an icon,
// modifying login settings or sending input to the user's desktop.
int checkDesktop(HWND hwnd) {
    if (!menu.hwnd || !menu.prepare(2)) return 78;
    Preferences prefs;
    menu.place({0,0,1920,1080},1910,940,1900);
    if (menu.pos.x+menu.width*menu.unit>1920 || menu.pos.y<0) return 79;
    for (auto& glyph:bubbleGlyphs) {
        bool visible=false;
        for (auto row:glyph) {
            if (row>=4096) return 80;
            if (row) visible=true;
        }
        if (!visible) return 80;
    }
    // The word moves even when the hit box stays still.
    menu.draw(prefs,0);
    int y0=0,y1=0;
    for (int y=10;y<30;++y) if (menu.art[y][27]==BubbleMenu::ink) y0=y;
    menu.draw(prefs,480);
    for (int y=10;y<30;++y) if (menu.art[y][27]==BubbleMenu::ink) y1=y;
    if (!y0 || y1!=y0+1 || menu.art[4][4]!=0) return 100;
    for (int i=0;i<3;++i) {
        prefs.halves=2+i;
        if (menu.at(menu.centers[i],menu.first)!=i || !menu.paint(prefs,150*i)) return 81;
    }
    prefs.startup=prefs.fullscreen=prefs.through=true;
    for (int row=1;row<=4;++row)
        if (menu.at(menu.centers[2],menu.first+row*menu.spacing)!=BubbleMenu::Login+row-1) return 82;
    if (!menu.paint(prefs,900) || menu.at(10,menu.panel+5)!=BubbleMenu::None) return 83;
    RECT monitor{0,0,2560,1440};
    if (!coversMonitor(monitor,monitor) || coversMonitor({0,0,2560,1380},monitor) ||
        coversMonitor({2560,0,5120,1440},monitor)) return 84;
    wchar_t command[512]{};
    if (!Preferences::command(command) || !wcsstr(command,L"\" --startup")) return 85;
    HICON icon=nestIcon(clips[HeadIcon].frame[0]);
    if (!icon) return 86;
    ICONINFO info{};
    if (!GetIconInfo(icon,&info)) { DestroyIcon(icon); return 101; }
    BITMAPINFO bi{};
    bi.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth=32; bi.bmiHeader.biHeight=-32;
    bi.bmiHeader.biPlanes=1; bi.bmiHeader.biBitCount=32;
    uint32_t iconPixels[32][32]{};
    int lines=GetDIBits(menu.dc,info.hbmColor,0,32,iconPixels,&bi,DIB_RGB_COLORS);
    DeleteObject(info.hbmColor); DeleteObject(info.hbmMask);
    DestroyIcon(icon);
    int solid=0,amber=0;
    for (auto& row:iconPixels) for (auto pixel:row) {
        if (pixel>>24) ++solid;
        if (pixel==palette[Gold] || pixel==palette[Amber]) ++amber;
    }
    if (lines!=32 || !amber || solid<130 || solid>690 || iconPixels[0][0] || iconPixels[31][31]) return 102;
    // A nose emerging at the mouth and a trailing tail entering it must be
    // separate from the full-sized airborne silhouette.
    for (int clip: {Jump,Emerge}) {
        const auto& motion=clips[clip];
        auto area=[&](int i) {
            auto bytes=motion.frame[i].rows;
            int count=0;
            for (int y=0;y<H;++y) {
                int width=bytes[1]; bytes+=2;
                if (!y && width) return -1;
                for (int j=0;j<width;++j) count+=*bytes++!=0;
            }
            return count;
        };
        int body=area(clip==Jump?17:26);
        int tip=area(clip==Jump?45:1);
        if (body<400 || tip<=0 || tip>=body/3) return 103;
    }
    setThrough(hwnd,true);
    if (!(GetWindowLongPtrW(hwnd,GWL_EXSTYLE)&WS_EX_TRANSPARENT)) return 87;
    setThrough(hwnd,false);
    if (GetWindowLongPtrW(hwnd,GWL_EXSTYLE)&WS_EX_TRANSPARENT) return 88;
    for (double zoom: {1.,1.5,2.,3.,4.5,6.}) {
        Pet p;
        p.work=monitor; p.x=1150;
        if (!p.surface.resize(zoom)) return 89;
        auto& s=p.surface;
        for (int dir: {-1,1}) {
            p.facing=dir;
            if (!p.show(hwnd)) return 90;
            for (int y=0;y<H;++y) for (int x=0;x<W;++x) {
                int col=dir>0?x:W-1-x;
                POINT at{s.screen.x+s.edge[col],s.screen.y+s.edge[y]};
                if (s.contains(at)!=s.hit[y][x]) return 91;
            }
        }
    }
    for (int initial: {Idle,Stand,Asleep,Nod,Lie,Wake,Rise,Turn,FirstPath}) {
        Pet p;
        p.work=monitor; p.x=1024; p.facing=-1;
        if (!p.surface.resize(2)) return 92;
        p.state=initial;
        if (initial==FirstPath) {
            p.goal=300; p.continueForward(0,0); p.index=8;
        }
        ULONGLONG now=500;
        p.goHome({2380,1460},now);
        bool ran=false,jumped=false;
        for (int n=0;n<650 && !p.atHome;++n) {
            now+=p.step(now);
            if (p.state>=FirstPath) {
                if (clips[p.state].gait!=Run) return 93;
                ran=true;
            }
            if (p.state==Jump) {
                if (p.facing!=1 || !p.show(hwnd)) return 94;
                jumped=true;
            }
        }
        if (!ran || !jumped || !p.atHome || p.homing) return 95;
        p.recall(now);
        if (p.atHome || p.homing || p.state!=Emerge || !p.show(hwnd)) return 96;
        for (int n=0;n<60 && p.state==Emerge;++n) {
            now+=p.step(now);
            if (!p.show(hwnd)) return 98;
        }
        if (p.state!=Stand || p.facing!=-1) return 99;
        p.request(800,now);
        if (p.state<FirstPath) return 97;
    }
    return 0;
}

// Non-interactive smoke test. Never shows the window or writes any frames to disk.
int check(HWND hwnd) {
    if (int code=checkDesktop(hwnd)) return code;
    if (int code=checkContact(hwnd)) return code;
    if (int code=checkRest(hwnd)) return code;
    if (int code=checkAttention()) return code;
    for (int g=Walk;g<=Sprint;++g) if (closest(g,0)<0) return 11;
    ULONGLONG now=0;
    uint64_t seen=0;
    for (int i=0;i<600;++i) {
        auto delay=pet.step(now);
        if (pet.index<0 || pet.index>=clips[pet.state].count) return 12;
        if (pet.state<FirstPath) seen|=1ull<<pet.state;
        if (!(i%10) && !pet.show(hwnd)) return 13;
        now+=delay;
    }
    if ((seen&63u)!=63u) return 14;
    // Exercise the same path planner as Alt-click at a fixed logical resolution.
    Pet demo;
    demo.work={0,0,1920,1080};
    if (!demo.surface.resize(1)) return 15;
    demo.x=440;
    for (int g=Walk;g<=Sprint;++g) {
        double target=demo.x+(g==Walk?92:g==Run?-302:1440);
        demo.request(target,now);
        bool correct=false;
        for (int i=0;i<500;++i) {
            now+=demo.step(now);
            if (demo.state>=FirstPath) correct=clips[demo.state].gait==g;
            if (demo.state==Idle && !demo.pending) break;
        }
        if (!correct || std::abs(demo.x-target)>.1) return 15+g;
    }
    // Retarget a moving walk, then interrupt an already braking sprint.
    demo.x=320;
    demo.facing=1;
    demo.goal=498;
    demo.continueForward(0,0);
    demo.index=10;
    double before=demo.currentX();
    demo.request(1750,now);
    if (demo.state<FirstPath || clips[demo.state].gait!=Sprint || demo.pending ||
        std::abs(demo.currentX()-before)>.01) return 21;
    now+=demo.step(now);
    demo.step(now);
    if (demo.currentX()<=before) return 22;
    demo.index=clips[demo.state].cut+3;
    before=demo.currentX();
    demo.request(before+110,now);
    if (demo.state<FirstPath || demo.pending || demo.landing!=demo.goal ||
        std::abs(demo.currentX()-before)>.01) return 23;
    demo.request(230,now);
    if (!demo.turning() || std::abs(demo.currentX()-before)>.01) return 24;
    demo.step(now+350);
    before=demo.currentX();
    demo.request(1800,now+350);
    if (!demo.rewind || std::abs(demo.currentX()-before)>.01) return 25;
    demo.step(now+900);
    if (demo.state<FirstPath || demo.facing!=1 || demo.landing!=1800) return 26;
    now+=900;
    demo.request(230,now);
    bool changed=false;
    for (int i=0;i<750;++i) {
        now+=demo.step(now);
        if (!changed && demo.state>=FirstPath && demo.index>12) {
            double before=demo.currentX();
            demo.request(1650,now);
            if (!demo.turning() || std::abs(demo.currentX()-before)>.01) return 19;
            changed=true;
        }
        if (changed && demo.state==Idle) break;
    }
    if (!changed || std::abs(demo.x-1650)>.1) return 20;
    for (int i=Turn;i<FirstPath;++i)
        if (clips[i].fps!=30 || clips[i].count!=(i==Turn?48:37)) return 27;
    demo.x=600; demo.facing=1;
    demo.state=Stand; demo.loops=1;
    demo.request(300,now);
    demo.step(now+1599);
    if (demo.state!=Turn || demo.currentX()!=600) return 76;
    demo.step(now+1600);
    if (demo.state<FirstPath || demo.facing!=-1 || demo.landing!=300) return 77;
    now+=1600;
    // The first turn interval carries the previous speed. Later the body must
    // reverse direction, and a sprint must carry farther than a normal run.
    double previous=0;
    for (int gait: {Run,Sprint}) {
        demo.x=170; demo.goal=gait==Sprint?1730:1320; demo.facing=1;
        demo.continueForward(0,0);
        const Clip& c=clips[demo.state];
        if (c.gait!=gait) return 28;
        demo.index=42;
        double speed=c.pace(42)*(demo.goal-demo.x)/(c.length()-demo.distance0);
        double initial=demo.currentX();
        demo.request(115,now);
        demo.step(now+34);
        if (std::abs(30*(demo.currentX()-initial)-speed)>1) return 29;
        demo.step(now+480);
        double forward=demo.currentX()-initial;
        if (forward<=previous || forward<=0) return 30;
        previous=forward;
        demo.step(now+1233);
        if (!demo.turning() || demo.currentX()>=initial+forward) return 31;
        demo.step(now+1234);
        if (demo.facing!=-1 || demo.landing!=115 || demo.state<FirstPath) return 32;
        now+=1300;
    }
    demo.x=demo.limit(1920)-6; demo.facing=1;
    demo.beginTurn(7.68*PPM);
    demo.index=14;
    if (demo.currentX()>demo.limit(1920) || demo.currentX()<=demo.x) return 33;
    if (!demo.surface.resize(2)) return 34;
    demo.work.right=2560;
    if (demo.gaitFor(895)!=Run || demo.gaitFor(896)!=Sprint) return 35;
    return 0;
}
} // namespace

int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,PWSTR cmd,int) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    bool test=lstrcmpW(cmd,L"--check")==0;
    if (!test) {
        HWND previous=FindWindow(windowClass,nullptr);
        if (previous) {
            if (lstrcmpW(cmd,L"--startup")!=0) PostMessage(previous,WM_CLOSE,0,0);
            return 0;
        }
        settings.load();
    }
    if (!loadClips(instance) || !pet.layout(settings.halves)) return 2;
    WNDCLASS wc{};
    wc.hInstance=instance; wc.lpfnWndProc=proc;
    wc.hCursor=LoadCursor(nullptr,IDC_HAND); wc.lpszClassName=windowClass;
    if (!RegisterClass(&wc)) return 3;
    constexpr DWORD style=WS_EX_LAYERED|WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE|WS_EX_TOPMOST;
    HWND w=CreateWindowEx(style,windowClass,L"Taskbar Raptor",WS_POPUP,0,0,1,1,
                          nullptr,nullptr,instance,nullptr);
    if (!w) return 4;
    if (!createMenu(instance,w)) { DestroyWindow(w); return 6; }
    if (test) { int result=check(w); DestroyWindow(w); return result; }
    pet.start=GetTickCount64();
    inputStyle(w);
    if (!pet.show(w) || !SetTimer(w,1,pet.step(pet.start),nullptr) ||
        !SetTimer(w,2,25,nullptr)) return 5;
    if (settings.fullscreen) {
        SetTimer(w,3,500,nullptr);
        watchFullscreen(w);
    }
    if (!fullscreenHidden) ShowWindow(w,SW_SHOWNOACTIVATE);
    MSG msg;
    while (GetMessage(&msg,nullptr,0,0)>0) {
        TranslateMessage(&msg);
        DispatchMessage(&msg);
    }
    return 0;
}
