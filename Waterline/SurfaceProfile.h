#pragma once
#include <stdint.h>
#include <stddef.h>

// Arrays are relative to the full line and contain bottom - top elements.
void WLScoreSurface(const uint8_t *pixels, size_t stride, int width, int top,
                    int bottom, int columnSpacing, double priorFraction,
                    intptr_t *scores, uint8_t *lockEvidence);

void WLScoreSurfaceWithColor(const uint8_t *uv, size_t uvStride, const uint8_t *pixels, size_t stride, int width, int top,
                    int bottom, int columnSpacing, double priorFraction,
                    intptr_t *scores, uint8_t *lockEvidence);
