#pragma once

#include "bubble_type.h"

// The shell and type breathe at different rates. Button centres stay fixed.
struct BubbleMenu {
    enum Item { None=-1, One, Half, Double, Login, Fullscreen, Pass, Home };
    static constexpr int width=124, panel=108, height=126;
    static constexpr int centers[]={61,80,99};
    static constexpr int first=20, spacing=17;
    static constexpr uint32_t edge=0xff192538, rim=0xff98d7e8, glint=0xfff5ffff,
        ink=0xfff0f8fc, accent=0xffa7eff0, base=0xf0213044, dim=0xff547b92,
        highlight=0xff344e66, gold=0xffffcc73;
    HWND hwnd=nullptr;
    bool open=false;
    int unit=1, hover=None, stem=80;
    ULONGLONG started=0;
    POINT pos{};
    uint32_t art[height][width]{};
    HDC dc=nullptr;
    HBITMAP dib=nullptr;
    HGDIOBJ stock=nullptr;
    uint32_t* pixels=nullptr;

    void release() {
        if (stock) SelectObject(dc,stock);
        if (dib) DeleteObject(dib);
        if (dc) DeleteDC(dc);
        stock=nullptr; dib=nullptr; dc=nullptr; pixels=nullptr;
    }
    ~BubbleMenu() { release(); }
    bool prepare(int scale) {
        if (pixels && unit==scale) return true;
        release();
        unit=scale;
        dc=CreateCompatibleDC(nullptr);
        if (!dc) return false;
        BITMAPINFO info{};
        auto& h=info.bmiHeader;
        h.biSize=sizeof(h); h.biWidth=width*unit; h.biHeight=-height*unit;
        h.biPlanes=1; h.biBitCount=32; h.biCompression=BI_RGB;
        void* buffer=nullptr;
        dib=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&buffer,nullptr,0);
        if (!dib || !(stock=SelectObject(dc,dib))) { release(); return false; }
        pixels=static_cast<uint32_t*>(buffer);
        return true;
    }
    void place(const RECT& work,int center,int top,int nose) {
        int left=std::clamp(center-width*unit/2,int(work.left),
                            std::max(int(work.left),int(work.right)-width*unit));
        pos={left,std::max(int(work.top),top-height*unit-2)};
        stem=std::clamp((nose-left)/unit,22,width-23);
    }
    int at(int x,int y) const {
        if (x<10 || x>=width-10 || y<first-8 || y>first+4*spacing+8) return None;
        int row=(y-first+spacing/2)/spacing;
        if (row>0) return Login+row-1;
        for (int i=0;i<3;++i) if (std::abs(x-centers[i])<=9) return i;
        return None;
    }
    bool contains(POINT p) const {
        if (p.x<pos.x || p.x>=pos.x+width*unit || p.y<pos.y || p.y>=pos.y+panel*unit)
            return false;
        return art[(p.y-pos.y)/unit][(p.x-pos.x)/unit]!=0;
    }
    void rect(int x,int y,int w,int h,uint32_t color) {
        for (int j=y;j<y+h;++j) std::fill_n(art[j]+x,w,color);
    }
    static int bob(int tick,int offset) {
        static constexpr int wave[]={0,0,1,1,1,1,1,0,0,0,0,-1,-1,-1,-1,-1,0,0};
        return wave[(tick+offset)%18];
    }
    void shell(int tick) {
        // A softly pinched bubble, wider at the bottom. Side lobes and the
        // top reflection drift independently in whole pixels.
        double t=tick*.145;
        int edgeY[width]{};
        double cy[width],ry[width];
        for (int x=0;x<width;++x) {
            cy[x]=53.5+1.35*std::sin(x*.072+t)+.55*std::cos(x*.11-t);
            ry[x]=50+.9*std::cos(x*.045+t);
        }
        for (int y=0;y<panel;++y) {
            double cx=61.5+1.5*std::sin(y*.074-t)+.62*std::sin(y*.145+t);
            double rx=58.3+.038*(y-54)+.76*std::cos(y*.086+t);
            for (int x=0;x<width;++x) {
                double u=std::abs(x-cx)/rx,v=std::abs(y-cy[x])/ry[x];
                double d=u*u*u+v*v*v;
                if (d>=1.) continue;
                if (!edgeY[x]) edgeY[x]=y;
                uint32_t color=y<44?0xf025364c:base;
                if (d>.936) color=edge;
                else if (d>.860) color=(x+y<135?rim:dim);
                else if (d>.787) color=(x+y<106?dim:0xff304760);
                if (d>.84 && d<.934 && y>75 && x>78) color=0xff72b4cf;
                art[y][x]=color;
            }
        }
        for (int x=19;x<=39;++x) {
            int y=edgeY[x]+2;
            if (x<=28 || x>=34) rect(x,y,1,x<25?2:1,glint);
        }
        int k=79+bob(tick,2)*3;
        rect(k,edgeY[k]+2,5,1,rim);
        rect(10,35+bob(tick,9),2,4,glint);
        rect(12,32+bob(tick,9),2,2,glint);
        rect(106,80+bob(tick,12),2,2,rim);
    }
    void glyph(int index,int x,int y,uint32_t color) {
        for (int j=0;j<12;++j) for (int i=0;i<12;++i)
            if (bubbleGlyphs[index][j]&(1u<<(11-i))) art[y+j][x+i]=color;
    }
    void digit(int d,int x,int y,uint32_t c) {
        static constexpr int bits[][7]={
            {4,12,4,4,4,4,14},
            {14,17,1,2,4,8,31},
            {31,16,30,1,1,17,14}
        };
        for (int j=0;j<7;++j) for (int i=0;i<5;++i)
            if (bits[d][j]&(16>>i)) art[y+j][x+i]=c;
    }
    void orb(int x,int y,int r,bool checked,bool hot,bool home=false) {
        uint32_t bright=home?gold:accent;
        for (int j=-r;j<=r;++j) for (int i=-r;i<=r;++i) {
            int d=i*i+j*j;
            if (d>r*r+r/2) continue;
            uint32_t color=checked?bright:(hot?highlight:0xff263a50);
            if (d>(r-1)*(r-1)) color=hot||checked?bright:(j>=2?dim:rim);
            else if (j==r-2) color=checked?0xff71bacd:dim;
            art[y+j][x+i]=color;
        }
        if (r<=4) {
            art[y-r/2][x-r/2]=glint;
            return;
        }
        rect(x-4,y-3,2,2,glint); rect(x-3,y-4,2,1,glint);
        if (checked) {
            for (int i=0;i<3;++i) rect(x-4+i,y+i,2,2,edge);
            for (int i=0;i<6;++i) rect(x-2+i,y+2-i,2,2,edge);
        }
    }
    void draw(const Preferences& settings,ULONGLONG now) {
        std::memset(art,0,sizeof(art));
        int tick=int(((now-started)/120)%3600);
        shell(tick);
        int drift=stem>width/2?1:-1;
        orb(stem+bob(tick,2),panel+2+bob(tick,0),4,false,false);
        orb(stem+drift*6+bob(tick,4),panel+11+bob(tick,6),2,false,false);
        bool on[]={settings.startup,settings.fullscreen,settings.through,false};
        for (int row=0;row<5;++row) {
            int cy=first+spacing*row;
            bool hot=row>0 && hover==Login+row-1;
            int offset=row==0?0:row==4?14:2+4*(row-1);
            int len=row==0 || row==4?2:4;
            int left=len==2?22:16;
            for (int i=0;i<len;++i) {
                int lift=bob(tick,3*i+4*row);
                glyph(offset+i,left+i*14,cy-6+lift,row==4?gold:hot?accent:ink);
            }
            if (row) orb(centers[2],cy,6,on[row-1],hot,row==4);
        }
        for (int i=0;i<3;++i) {
            int x=centers[i];
            bool selected=settings.halves==i+2;
            if (selected || i==hover) {
                int r=i==1?9:7;
                for (int y=-7;y<=7;++y) {
                    int a=r-std::max(0,std::abs(y)-4);
                    rect(x-a,first+y,2*a+1,1,selected?accent:highlight);
                }
            }
            auto color=selected?edge:ink;
            int y=first-3+bob(tick,6+i*3);
            if (i==1) {
                digit(0,x-7,y,color);
                rect(x-1,y+5,2,2,color);
                digit(2,x+2,y,color);
            } else digit(i==0?0:1,x-2,y,color);
        }
    }
    bool paint(const Preferences& settings,ULONGLONG now) {
        if (!pixels) return false;
        draw(settings,now);
        int stride=width*unit;
        for (int y=0;y<height;++y) {
            auto row=pixels+y*unit*stride;
            for (int x=0;x<width;++x) std::fill_n(row+x*unit,unit,art[y][x]);
            for (int j=1;j<unit;++j) std::memcpy(row+j*stride,row,stride*sizeof(uint32_t));
        }
        SIZE size{stride,height*unit};
        BLENDFUNCTION blend{AC_SRC_OVER,0,255,AC_SRC_ALPHA};
        POINT source{};
        return UpdateLayeredWindow(hwnd,nullptr,&pos,&size,dc,&source,0,&blend,ULW_ALPHA);
    }
};
