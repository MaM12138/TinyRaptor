/*
 * Build-only orthographic pixel renderer. Meshes have flat, sRGB face colors.
 * The executable gets indexed scanlines, horizontal travel and stride phase.
 */
#include "pixels.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace {
using std::min;
using std::max;
constexpr int S = 4, SW = W*S, SH = H*S;
constexpr float floorY = H-1;
struct Vec {
    float x,y,z;
    Vec operator+(Vec b) const { return {x+b.x,y+b.y,z+b.z}; }
    Vec operator-(Vec b) const { return {x-b.x,y-b.y,z-b.z}; }
    Vec operator*(float k) const { return {x*k,y*k,z*k}; }
    float dot(Vec b) const { return x*b.x+y*b.y+z*b.z; }
    Vec cross(Vec b) const { return {y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x}; }
};
struct Tint { float r,g,b,a; };
struct Transform {
    Vec x,y,z,p;
    Vec operator()(Vec v) const { return p+x*v.x+y*v.y+z*v.z; }
};
struct Mesh {
    unsigned kind;
    std::vector<Vec> folded;
    std::vector<Vec> v;
    std::vector<Tint> tint;
};
struct Sample { float depth, value; bool brown; };
Sample zbuf[SH][SW];
uint8_t img[H][W];
uint8_t solid[H][W];
std::vector<Mesh> parts;
Transform skull;
FILE *src,*dest;

void require(bool ok, const char *reason) {
    if (!ok) { std::fprintf(stderr, "Pixel build: %s\n",reason); std::exit(2); }
}
template<class T> T readOne() {
    T t;
    require(std::fread(&t,sizeof(T),1,src)==1,"incomplete rig input");
    return t;
}
template<class T> void writeOne(T t) {
    require(std::fwrite(&t,sizeof(t),1,dest)==1,"could not write resource");
}
template<class T> void readArray(std::vector<T>& v, unsigned n) {
    v.resize(n);
    require(std::fread(v.data(),sizeof(T),n,src)==n,"invalid mesh");
}

// Perspective tightens only as each part of the animal crosses the tray.
bool atMouth=false;
float mouth=0;
float sx(Vec p) {
    if (atMouth && p.y<.60f) {
        float t=std::clamp(p.y/.60f,0.f,1.f);
        p.x=mouth+(p.x-mouth)*(.24f+.76f*t*t*(3-2*t));
    }
    return W/2 + p.x*PPM;
}
float sy(Vec p) { return floorY - p.y*PPM; }
Vec screen(Vec p) { return {sx(p)*S,sy(p)*S,p.z}; }

void triangle(Vec a, Vec b, Vec c, Tint col) {
    Vec u=b-a, v=c-a, normal=v.cross(u);
    if (std::abs(normal.z)<1.e-9f) return;
    // Keep both sides of the thin feather tips.
    normal=normal*((normal.z>0?1.f:-1.f)/std::sqrt(normal.dot(normal)));
    float light=normal.dot({.35f,.82f,.45f});
    float value=(.28f*col.r+.56f*col.g+.16f*col.b)*(.77f+.47f*max(0.f,light));
    if (a.z < -.06f) value*=.78f; // opposite limbs
    bool brown=col.r-col.g>.075f && col.g<.46f;
    Vec p=screen(a), q=screen(b), r=screen(c);
    int x0=max(0,int(min({p.x,q.x,r.x}))), x1=min(SW-1,int(max({p.x,q.x,r.x})));
    int y0=max(0,int(min({p.y,q.y,r.y}))), y1=min(SH-1,int(max({p.y,q.y,r.y})));
    u=q-p; v=r-p;
    float det=u.x*v.y-v.x*u.y;
    if (std::abs(det)<.00001f) return;
    float inv=1.f/det;
    for (int y=y0;y<=y1;++y) {
        float dy=y+.5f-p.y;
        for (int x=x0;x<=x1;++x) {
            float dx=x+.5f-p.x;
            float s=(dx*v.y-dy*v.x)*inv, t=(u.x*dy-u.y*dx)*inv;
            if (s<0 || t<0 || s+t>1) continue;
            float z=p.z+u.z*s+v.z*t;
            if (z>zbuf[y][x].depth) zbuf[y][x]={z,value,brown};
        }
    }
}

void pixels(bool separate) {
    // Resolve coverage BEFORE quantization. Small feathers form stable masses of color.
    for (int y=0;y<H;++y) for (int x=0;x<W;++x) {
        int count=0, brown=0;
        float light=0;
        for (int j=0;j<S;++j) for (int i=0;i<S;++i) {
            const auto& p=zbuf[y*S+j][x*S+i];
            if (p.depth<=-9) continue;
            ++count; light+=p.value; brown+=p.brown;
        }
        uint8_t ink=Clear;
        if (count>=6) {
            float v=light/count;
            ink=std::clamp(int(v*11.0f+.7f),int(Shadow),int(Sun));
            if (brown*2>count) ink=v<.29f?Bark:(v<.41f?Bronze:Ochre);
        }
        solid[y][x]=ink;
    }
    // A moving neck and its torso share one contour after compositing.
    if (separate) std::memcpy(img,solid,sizeof(img));
    else for (int y=0;y<H;++y) for (int x=0;x<W;++x) img[y][x]=contour(solid,x,y);
}

void dot(int x,int y,Ink ink) {
    if (x>=0 && x<W && y>=0 && y<H) img[y][x]=ink;
}
void face(unsigned lid,bool watching) {
    // Pixel features follow skull landmarks, including when the animal faces the viewer.
    for (int side : {-1,1}) {
        Vec n=skull.x*.174f+skull.z*(side*.985f);
        // An upward or downward tilt can foreshorten both normals at once.
        // A tracking head always faces the screen, so retain its nearer eye.
        if (watching ? n.z<-.045f : (n.z<.23f && !(skull.x.z>.94f && n.z>-.08f))) continue;
        Vec p=skull({.051f,.039f,.119f*side});
        int x=int(sx(p)), y=int(sy(p)), k=skull.x.x<0?-1:1;
        if (lid==2) {
            for (int i=-2;i<=2;++i) {
                int lift=std::abs(i)==2?1:0;
                dot(x+i,y-lift-1,Stone);
                dot(x+i,y-lift,Outline);
            }
        } else if (lid==1) {
            for (int i=-2;i<=2;++i) dot(x+i,y,Outline);
            dot(x-k,y,Amber);
        } else {
            for (int i=-2;i<=2;++i) dot(x+i,y,Outline);
            for (int i=-1;i<=1;++i) {
                dot(x+i,y-1,Outline); dot(x+i,y+1,Outline);
            }
            dot(x-k,y,Amber); dot(x+k,y,Gold);
            dot(x-k,y-1,Glint);
        }
        Vec nose=skull({.248f,.027f,.055f*side});
        dot(int(sx(nose)),int(sy(nose)),Outline);
    }
}

void bubble(float t) {
    // One breath. Air gathers at the nostril, lifts off and breaks into tiny highlights.
    if (t<.25f) return;
    float phase=(t-.25f)/.75f;
    int direction=skull.x.x<0?-1:1;
    Vec p=skull({.25f,.045f,direction*.05f});
    float free=std::clamp((phase-.36f)/.64f,0.f,1.f);
    int r=1+int(std::round(4*min(1.f,phase*2.2f)));
    int x=int(sx(p))+direction*(2+int(std::round(6*phase+1.5f*std::sin(7*phase))));
    int y=int(sy(p))-r-int(std::round(19*free));
    require(x>=7 && y>=7 && x+7<W && y+r<H,"bubble outside sprite");
    if (phase>.85f) {
        int d=phase>.93f?7:5;
        dot(x-d,y-2,Spark); dot(x+d,y+1,BubbleEdge);
        dot(x+1,y-d,Spark); dot(x-2,y+d,BubbleEdge);
        return;
    }
    for (int j=-r;j<=r;++j) for (int i=-r;i<=r;++i) {
        int d=i*i+j*j;
        if (d>r*r+r/2) continue;
        if (d>r*r-r) dot(x+i,y+j,j>1?BubbleShade:BubbleEdge);
        else if (!img[y+j][x+i]) dot(x+i,y+j,BubbleBody);
    }
    dot(x-r/2,y-r/2,Spark);
    if (r>=3) dot(x-r/2+1,y-r/2-1,Spark);
    if (r>=4) dot(x+2,y+2,BubbleEdge);
}

void frame(int clip) {
    float travel=readOne<float>();
    float phase=readOne<float>();
    float pivot=readOne<float>();
    auto lid=readOne<uint32_t>();
    float breath=readOne<float>();
    const bool torso=bodyLayer(clip);
    const bool airborne=clip==Jump || clip==Emerge;
    atMouth=(clip==Jump && phase>.42f) || (clip==Emerge && phase<.42f);
    mouth=pivot+(clip==Jump?3.20f:0.f)-travel;
    Vec joint{};
    for (auto& row:zbuf) for (auto& p:row) p.depth=-10.f;
    for (const auto& part:parts) {
        auto m=readOne<Transform>();
        if (clip==HeadIcon && part.kind!=1) continue;
        if (part.kind==3) joint=m.p;
        if (clip==Bubble) {
            if (part.kind==1) skull=m;
            continue;
        }
        bool head=part.kind==1 || part.kind==3;
        if ((torso && head) || (clip==Gaze && !head)) continue;
        if (part.kind==1) skull=m;
        float fold=std::clamp((.83f-m.p.y)/.44f,0.f,1.f);
        fold=fold*fold*(3-2*fold);
        if (airborne) fold=breath;
        // The neck centerline bows out from the root-to-skull chord.
        float bow=std::clamp((1.f-std::sqrt(m.x.dot(m.x)))/.16f,0.f,1.f);
        auto vertex=[&](size_t i) {
            Vec v=part.v[i];
            if (part.kind==2) v=v+(part.folded[i]-v)*fold;
            if (part.kind==3 && bow>.001f) {
                float u=std::clamp(v.x/.50f,0.f,1.f);
                float slope=.89f*bow*(2*u-1.f);
                float lateral=v.z/std::sqrt(1+slope*slope);
                v.x-=slope*lateral;
                v.z=lateral-.445f*bow*u*(1-u);
            }
            return m(v);
        };
        // For rear-facing poses even the lowest jaw vertex must clear the
        // shoulder before the head layer is attached to the turning torso.
        if (clip==Gaze && part.kind==1 && m.x.x<-.69f && m.x.y<0)
            for (auto v:part.v) require(m(v).y>joint.y+.15f,"jaw below shoulder clearance");
        for (size_t i=0;i<part.v.size();i+=3)
            triangle(vertex(i),vertex(i+1),vertex(i+2),part.tint[i]);
    }
    pixels(torso || clip==Gaze);
    writeOne(travel*PPM);
    writeOne(phase);
    writeOne(pivot*PPM);
    writeOne(uint8_t(std::clamp(int(sx(joint)),0,W-1)));
    writeOne(uint8_t(std::clamp(int(sy(joint)),0,H-1)));
    // Only the pixels changed by closing the eyes are needed for a tap during
    // locomotion or a blink at any of the gaze angles.
    struct Change { uint8_t x,y,ink; };
    std::array<Change,64> changes;
    unsigned n=0;
    if (!torso && lid!=2) {
        uint8_t clean[H][W], closed[H][W];
        std::memcpy(clean,img,sizeof(img));
        face(2,clip==Gaze);
        std::memcpy(closed,img,sizeof(img));
        std::memcpy(img,clean,sizeof(img));
        face(lid,clip==Gaze);
        for (int y=0;y<H;++y) for (int x=0;x<W;++x) if (img[y][x]!=closed[y][x]) {
            require(n<changes.size(),"too many eyelid pixels");
            changes[n++]={uint8_t(x),uint8_t(y),closed[y][x]};
        }
    } else if (!torso && clip!=Bubble) face(lid,false);
    writeOne(uint8_t(n));
    for (unsigned i=0;i<n;++i) writeOne(changes[i]);
    if (clip==Bubble) bubble(breath);
    for (auto& row:img) {
        int left=0, end=W;
        while (left<W && !row[left]) ++left;
        while (end>left && !row[end-1]) --end;
        writeOne(uint8_t(left)); writeOne(uint8_t(end-left));
        require(std::fwrite(row+left,1,end-left,dest)==size_t(end-left),"resource write error");
    }
}
} // namespace

int main() {
    src=std::fopen("actor.tmp","rb");
    dest=std::fopen("pet.resdata","wb");
    require(src && dest,"cannot open build files");
    unsigned count=readOne<uint32_t>();
    require(count==25,"expected 25 bones");
    parts.resize(count);
    for (auto& m:parts) {
        m.kind=readOne<uint32_t>();
        unsigned n=readOne<uint32_t>();
        require(n && n%3==0 && n<=300000,"bad triangle count");
        readArray(m.v,n); readArray(m.tint,n);
        if (m.kind==2) readArray(m.folded,n);
    }
    writeOne(signature);
    unsigned previous=0, shared=0;
    int clip=0;
    while (unsigned rate=readOne<uint32_t>()) {
        unsigned gait=readOne<uint32_t>(), cut=readOne<uint32_t>(), n=readOne<uint32_t>();
        require(rate<=60 && n && n<360 && cut<n && gait<=Sprint,"bad clip header");
        writeOne(rate); writeOne(gait); writeOne(cut); writeOne(n);
        // Identical acceleration up to the previous branch is stored only once.
        if (previous!=gait) shared=0;
        require(shared<=cut,"approaches must be sorted");
        require(!std::fseek(src,long(shared*(20+count*sizeof(Transform))),SEEK_CUR),"bad prefix");
        if (clip==Gaze) require(n==yawCount*pitchCount,"gaze dimensions");
        for (unsigned j=shared;j<n;++j) frame(clip);
        ++clip;
        previous=gait; shared=cut;
    }
    writeOne(0u);
    require(std::fclose(dest)==0,"could not finish resource");
    std::fclose(src);
}
