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
int main(void) {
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
    }
    for(int y=0;y<height;y++) memset(pixels[y],y>=320 ? 170:90,width);
    assert(abs(detect(1)-320)<=3);
    assert(eligible[320-top]);
    detect(.1);
    assert(!eligible[320-top]);
}
