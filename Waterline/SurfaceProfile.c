#include "SurfaceProfile.h"
#include <stdlib.h>
#include <math.h>

// Seven samples across the bottle. The third-lowest contrast requires five
// supporting columns, as in the single-edge detector used in build 41.
static int consensus(const int values[7]) {
    int first=256, second=256, third=256;
    for (int i=0; i<7; ++i) {
        int value=values[i];
        if (value<first) { third=second; second=first; first=value; }
        else if (value<second) { third=second; second=value; }
        else if (value<third) { third=value; }
    }
    return third;
}

void WLScoreSurface(const uint8_t *pixels, size_t stride, int width, int top,
                    int bottom, int spacing, double prior, intptr_t *scores,
                    uint8_t *lockEvidence) {
    const int height=bottom-top;
    if (height<=32 || spacing<=0 || 3*spacing+2>=width/2) return;
    uint8_t (*edge)[7]=calloc((size_t)height,sizeof(*edge));
    if (!edge) return;
    for (int y=3; y<height-3; ++y) {
        for (int i=0; i<7; ++i) {
            int x=width/2+(i-3)*spacing;
            int sum=0;
            for (int dx=-2; dx<=2; ++dx)
                sum+=pixels[(top+y+3)*stride+x+dx]-pixels[(top+y-3)*stride+x+dx];
            edge[y][i]=(uint8_t)(abs(sum)/5);
        }
    }
    // Projected front and back arcs approach each other toward the sides.
    // Match several apparent depths, including asymmetric perspective.
    for (int y=8; y<height-10; ++y) {
        int straight[7];
        for (int i=0;i<7;++i) straight[i]=edge[y][i];
        int single=consensus(straight), pair=0;
        for (int radius=4; radius<=height/24; radius+=2) {
            if (y-radius<3 || y+radius>=height-3) break;
            for (int shape=0;shape<4;++shape) {
                int both[7];
                for (int i=0;i<7;++i) {
                    int bend=(i-3)*(i-3)*radius/30;
                    int tilt=(shape==2 ? 1 : shape==3 ? -1 : 0)*(i-3)*radius/8;
                    int upper=y-radius+(shape==1 ? bend/2 : bend)+tilt;
                    int lower=y+radius-bend+tilt;
                    if (upper < 3 || lower >= height-3) { both[i]=0; continue; }
                    int a=edge[upper][i], b=edge[lower][i];
                    both[i]=a<b?a:b;
                }
                int support=consensus(both);
                if (support>pair) pair=support;
            }
        }
        double depth=(double)y/height;
        double region=1.0-0.80*fmax(0,1-depth/0.16)
                         -0.48*fmax(0,(depth-0.91)/0.09);
        double excess=1-depth-prior;
        double plausible=1.0-0.86*fmin(1,fmax(0,excess/0.10));
        int paired=pair>=8;
        double evidence=fmax(single,paired ? 2.4*pair+8 : 0);
        scores[y]=(intptr_t)lround(evidence*region*plausible);
        // Permit near-full scans with paired evidence and permit convincing
        // single edges in the body when the two projected arcs overlap.
        lockEvidence[y]=excess<=0.02 && (paired || (single>=16 && depth>0.15 && depth<0.94));
    }
    free(edge);
}
