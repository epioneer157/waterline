#include "../Waterline/SurfaceProfile.h"
#include <assert.h>
#include <string.h>
#include <stdlib.h>
enum { width=240,height=600,top=20,bottom=580 };
static uint8_t pixels[height][width], eligible[bottom-top];
static intptr_t scores[bottom-top];
static int detect(double prior) {
    memset(scores,0,sizeof scores);
    WLScoreSurface(&pixels[0][0],width,width,top,bottom,14,prior,scores,eligible);
    int best=0;
    for (int i=1;i<bottom-top;i++) if (scores[i]>scores[best]) best=i;
    return top+best;
}
static void checkColor(void) {
    enum { pitch=width+16 };
    static uint8_t uv[height/2][pitch], locks[bottom-top];
    static intptr_t colored[bottom-top];
    detect(1);
    for (int mode=0;mode<3;++mode) {
        memset(uv,120,sizeof uv);
        for (int y=150;y<height/2;++y)
            for (int x=0;x<width/2;++x)
                if (mode==2 || (mode==1 && abs(2*x-width/2)<10))
                    uv[y][2*x]=136;
        WLScoreSurfaceWithColor(&uv[0][0],pitch,&pixels[0][0],width,width,top,bottom,
                                14,1,colored,locks);
        assert(memcmp(locks,eligible,sizeof locks)==0);
        if (mode<2) assert(memcmp(colored,scores,sizeof scores)==0);
        else assert(colored[300-top]>scores[300-top] && colored[300-top]<=scores[300-top]+6);
    }
}
static void checkWalls(void) {
    intptr_t withoutWalls=0;
    for (int visible=0;visible<=1;++visible) {
        for (int y=0;y<height;++y) {
            for (int x=0;x<width;++x) {
                int dx=abs(x-width/2);
                int half=13-dx*dx/500;
                int inside=dx<80;
                pixels[y][x]=inside && abs(y-300)<=half ? 140 : 90;
                if (visible && !inside) pixels[y][x]=30;
            }
        }
        detect(1);
        if (!visible) withoutWalls=scores[300-top];
        else assert(scores[300-top]>withoutWalls && scores[300-top]<=withoutWalls+6);
    }
}

int main(void) {
    checkWalls();
    for(int tilt=-1;tilt<=1;tilt++) {
        memset(pixels,90,sizeof pixels);
        for(int x=0;x<width;x++) {
            int dx=x-width/2;
            int bend=dx*dx/420;
            int mid=300+tilt*dx/10;
            for(int y=0;y<height;y++) {
                if(y>top+12 && y<top+27) pixels[y][x]=200;
                if(y>=mid-13+bend && y<=mid+13-bend) pixels[y][x]=135;
            }
        }
        assert(abs(detect(1)-300)<6 && abs(detect(.625)-300)<6);
        assert(eligible[300-top]);
        checkColor();
    }
    for(int y=0;y<height;y++) memset(pixels[y],y>=320 ? 170:90,width);
    assert(abs(detect(1)-320)<=3);
    assert(eligible[320-top]);
    detect(.1);
    assert(!eligible[320-top]);
}
