#pragma once
#include <cstdint>

// Pixel coordinates before the integer display scale. Last row touches the taskbar.
constexpr int W = 168, H = 100; // room for the crest of the tray jump
constexpr float PPM = 40.0f;
constexpr uint32_t signature = 0x43545052;
constexpr int levels=5, bends=5, yawCount=21, pitchCount=15;
enum ClipId { Idle, Nod, Asleep, Wake, Rise, Lie, Bubble, WatchBody,
              StrokeBody=WatchBody+bends, Gaze=StrokeBody+bends, SleepStroke,
              Jump=SleepStroke+levels, Emerge, HeadIcon, Stand, StandBody, Turn=StandBody+bends,
              MovingTurn, FirstPath=MovingTurn+5 };
constexpr bool bodyLayer(int clip) {
    return (clip>=WatchBody && clip<Gaze) || (clip>=StandBody && clip<Turn);
}
enum Gait { Still, Walk, Run, Sprint };
constexpr float hipOffset = PPM * .38f;
enum Ink : uint8_t {
    Clear, Outline, Shadow, Slate, Steel, Ash, Grey, Stone, Fawn, Sand, Cream, Sun,
    Bark, Bronze, Ochre, Amber, Gold, Glint, BubbleEdge, BubbleBody, BubbleShade, Spark
};
// Trace only the outside of the combined silhouette. Eye lines are already
// inked and must never be treated as feather shading.
inline uint8_t contour(const uint8_t (&raw)[H][W],int x,int y) {
    uint8_t ink=raw[y][x];
    bool up=y>0 && raw[y-1][x], down=y+1<H && raw[y+1][x];
    if (ink==Clear) {
        bool side=(x>0 && raw[y][x-1]) || (x+1<W && raw[y][x+1]);
        return up || down || side ? Outline : Clear;
    }
    if (ink>=Shadow && ink<=Sun) {
        if (!up && down) return uint8_t(ink+2>Sun?int(Sun):ink+2);
        if (!down && up) return uint8_t(ink-2<Shadow?int(Shadow):ink-2);
    }
    return ink;
}
// 0xAARRGGBB in premultiplied BGRA memory order for UpdateLayeredWindow.
constexpr uint32_t palette[] = {
    0, 0xff191925, 0xff262634, 0xff363646, 0xff484959, 0xff5c5c6b,
    0xff74717a, 0xff90898a, 0xffafa094, 0xffceb99e, 0xffead6b3, 0xffffebc8,
    0xff543c39, 0xff855741, 0xffb27a4c, 0xffe68a25, 0xffffc34c, 0xfffff8de,
    0xee9dc9d8, 0x55324951, 0xaa50758a, 0xffe8ffff
};
