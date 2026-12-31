#pragma once

// Local coordinates use sprite pixels, +x toward the animal's nose and +y up.
// Aim from a stable point between the shoulder and the resting eyes, never
// from the moving snout. Otherwise a stationary pointer can cause oscillation.
struct Contact {
    bool down=false, nearby=false;
    int level=0, gaze=-1;
    double yaw=.24, pitch=-.14;
    ULONGLONG pressedAt=0, relaxAt=0, fadeAt=0;

    void press(ULONGLONG now) {
        down=true;
        pressedAt=now;
        // React on the button edge. Let even a very short tap finish its nuzzle.
        level=std::max(level,3);
        relaxAt=now+220;
        fadeAt=now+40;
    }
    void release() { down=false; }
    bool engaged() const { return down || level || nearby || gaze>=0; }
    int pose(int state) const {
        if (state==Asleep && level) return SleepStroke+level-1;
        if ((state==Idle || state==Stand) && gaze>=0) {
            // The eyes lead. The shoulders follow only once the head turns
            // toward the viewer, reaching full retraction on the way back.
            int bend=std::clamp((gaze%yawCount-5)/3,0,bends-1);
            if (state==Stand) return StandBody+bend;
            return (level>=3?StrokeBody:WatchBody)+bend;
        }
        return state;
    }
    static double ease(double a,double goal,double limit) {
        double delta=goal-a;
        return std::abs(delta)<.025?goal:a+std::clamp(delta*.34,-limit,limit);
    }
    bool update(ULONGLONG now, int state, bool watch, double dx, double dy, int frame) {
        int oldLevel=level, oldGaze=gaze;
        if (level && now>=fadeAt) {
            if (down || now<relaxAt) level=std::min(level+1,levels);
            else --level;
            fadeAt=now+40;
        }
        double side=dx-std::clamp(dx,-116.,12.);
        double radius=nearby?87.:76.;
        nearby=watch && side*side+dy*dy<radius*radius;
        if (!watch || (!nearby && !level && gaze<0)) {
            gaze=-1;
            return oldLevel!=level || oldGaze!=gaze;
        }

        // A small virtual distance toward the viewer keeps the turn smooth
        // as the pointer crosses the line between the eyes and the shoulder.
        double aim=std::clamp(std::atan2(11.,dx),.10,2.90);
        double lift=std::clamp(std::atan2(dy,std::hypot(11.,dx)+3.),-.70,.98);
        double phase=frame*(6.283185307179586/64.);
        double idleYaw=state==Idle?.28-.17*std::sin(phase)-.085*std::sin(3*phase):.12;
        double idlePitch=state==Idle?-.163+.069*std::sin(2*phase)+.033*std::sin(5*phase):-.14;
        if (gaze<0) { yaw=idleYaw; pitch=idlePitch; }
        if (level) {
            double rub=std::sin(4*phase);
            aim=.48+.55*aim+.16*rub;
            lift=.06+.17*rub;
        } else if (!nearby) {
            aim=idleYaw; lift=idlePitch;
        }
        yaw=ease(yaw,aim,.235);
        pitch=ease(pitch,lift,.16);
        int col=std::clamp(int(std::lround((yaw-.10)/.14)),0,yawCount-1);
        int row=std::clamp(int(std::lround((pitch+.70)/.12)),0,pitchCount-1);
        gaze=row*yawCount+col;
        if (!nearby && !level && std::abs(yaw-aim)<.09 && std::abs(pitch-lift)<.09)
            gaze=-1;
        return oldLevel!=level || oldGaze!=gaze;
    }
};
