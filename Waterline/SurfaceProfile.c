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

// Compare the signed Cb/Cr shift above and below the matched arcs.
// Each patch averages nine chroma samples. Five columns must agree in direction.
static int tintBonus(const uint8_t *uv, size_t pitch, int width, int top,
                     int spacing, const int upper[7], const int lower[7]) {
    if (!uv) return 0;
    int change[7][2] = {{0}};
    for (int i=0; i<7; ++i) {
        int x=(width/2+(i-3)*spacing)/2;
        if (x<1 || x+1>=width/2) return 0;
        for (int k=0; k<2; ++k) {
            for (int dy=0; dy<3; ++dy) {
                const uint8_t *above=uv+((top+upper[i]-2)/2-dy)*pitch;
                const uint8_t *below=uv+((top+lower[i]+2)/2+dy)*pitch;
                for (int dx=-1; dx<=1; ++dx) {
                    int index=2*(x+dx)+k;
                    change[i][k]+=below[index]-above[index];
                }
            }
            change[i][k]/=9;
        }
    }
    // Project onto each observed direction. Opposite tint changes cancel as evidence.
    int strongest=0;
    for (int i=0; i<7; ++i) {
        double magnitude=hypot(change[i][0],change[i][1]);
        if (magnitude<5) continue;
        int projected[7];
        for (int j=0; j<7; ++j)
            projected[j]=(int)((change[i][0]*change[j][0]+change[i][1]*change[j][1])/magnitude);
        int support=consensus(projected);
        if (support>strongest) strongest=support;
    }
    return (int)fmin(6,fmax(0,strongest-4));
}

// Look for a persistent vertical edge on each side, then sample just inside
// those observed walls. Parallel bands do not count as converging arcs.
static int wallBonus(const uint8_t *pixels, size_t pitch, int width, int top,
                     int height, int y, int spacing, int radius, int tilt) {
    if (radius<8 || y<radius+12 || y+radius+12>=height) return 0;
    int center=width/2;
    int limit=7*spacing;
    if (limit>center-4) limit=center-4;
    for (int sign=-1;sign<=1;sign+=2) {
        int wall=0, strongest=11;
        for (int offset=4*spacing;offset<=limit;offset+=2) {
            int x=center+sign*offset;
            int persistent=255;
            for (int dy=-9;dy<=9;dy+=9) {
                const uint8_t *line=pixels+(top+y+dy)*pitch;
                int edge=abs(line[x+2]-line[x-2]);
                if (edge<persistent) persistent=edge;
            }
            if (persistent>strongest) { strongest=persistent; wall=offset; }
        }
        if (!wall) return 0;
        int offset=wall*9/10;
        int x=center+sign*offset;
        int middle=y+sign*tilt*offset/(3*spacing);
        if (middle-radius-3<0 || middle+radius+3>=height) return 0;
        int support=0;
        for (int half=radius/3;half<=radius*2/3;half++) {
            const uint8_t *upper=pixels+(top+middle-half)*pitch+x;
            const uint8_t *lower=pixels+(top+middle+half)*pitch+x;
            int a=abs(upper[3*pitch]-upper[-(ptrdiff_t)(3*pitch)]);
            int b=abs(lower[3*pitch]-lower[-(ptrdiff_t)(3*pitch)]);
            if (a>=10 && b>=10) { support=1; break; }
        }
        if (!support) return 0;
    }
    return 6;
}

void WLScoreSurfaceWithColor(const uint8_t *uv, size_t uvStride, const uint8_t *pixels, size_t stride, int width, int top,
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
        int straight[7], bestUpper[7]={0}, bestLower[7]={0};
        for (int i=0;i<7;++i) straight[i]=edge[y][i];
        int single=consensus(straight), pair=0;
        for (int radius=4; radius<=height/24; radius+=2) {
            if (y-radius<3 || y+radius>=height-3) break;
            for (int shape=0;shape<4;++shape) {
                int both[7], upperRows[7], lowerRows[7];
                for (int i=0;i<7;++i) {
                    int bend=(i-3)*(i-3)*radius/30;
                    int tilt=(shape==2 ? 1 : shape==3 ? -1 : 0)*(i-3)*radius/8;
                    int upper=y-radius+(shape==1 ? bend/2 : bend)+tilt;
                    int lower=y+radius-bend+tilt;
                    upperRows[i]=upper; lowerRows[i]=lower;
                    if (upper < 3 || lower >= height-3) { both[i]=0; continue; }
                    int a=edge[upper][i], b=edge[lower][i];
                    both[i]=a<b?a:b;
                }
                int support=consensus(both);
                if (support>pair) {
                    pair=support;
                    for (int i=0;i<7;++i) {
                        bestUpper[i]=upperRows[i];
                        bestLower[i]=lowerRows[i];
                    }
                }
            }
        }
        double depth=(double)y/height;
        double region=1.0-0.80*fmax(0,1-depth/0.16)
                         -0.48*fmax(0,(depth-0.91)/0.09);
        double excess=1-depth-prior;
        double plausible=1.0-0.86*fmin(1,fmax(0,excess/0.10));
        int paired=pair>=8;
        double evidence=fmax(single,paired ? 2.4*pair+8 : 0);
        if (paired && uv && uvStride >= (size_t)width && 2.4*pair+8 >= single) {
            int safe=1;
            for (int i=0;i<7;++i)
                if (bestUpper[i]<8 || bestLower[i]>=height-8) safe=0;
            if (safe) evidence+=tintBonus(uv,uvStride,width,top,spacing,bestUpper,bestLower);
        }
        if (paired && 2.4*pair+8 >= single) {
            int radius=(bestLower[3]-bestUpper[3])/2;
            int tilt=(bestUpper[6]+bestLower[6]-bestUpper[0]-bestLower[0])/4;
            evidence+=wallBonus(pixels,stride,width,top,height,y,spacing,radius,tilt);
        }
        scores[y]=(intptr_t)lround(evidence*region*plausible);
        // Permit near-full scans with paired evidence and permit convincing
        // single edges in the body when the two projected arcs overlap.
        lockEvidence[y]=excess<=0.02 && (paired || (single>=16 && depth>0.15 && depth<0.94));
    }
    free(edge);
}

void WLScoreSurface(const uint8_t *pixels, size_t stride, int width, int top,
                    int bottom, int spacing, double prior, intptr_t *scores,
                    uint8_t *lockEvidence) {
    WLScoreSurfaceWithColor(NULL,0,pixels,stride,width,top,bottom,spacing,prior,scores,lockEvidence);
}
