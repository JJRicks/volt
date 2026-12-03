// Riding mode's night vision (NightVision.MATRIX, Android's ColorMatrix on the riding view's layer): every pixel of
// the riding view through a 4 x 5 colour matrix, given row by row from VoltKit (NightFade.matrix for a fade's amount).
// Android's ColorMatrix works on unpremultiplied 0...255 channels with offsets in 0...255; this does the same in 0...1.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 nightVision(float2 position, half4 color, device const float *m, int count) {
    float a = float(color.a);
    if (a <= 0.0 || count < 20) return color;
    float3 c = float3(color.rgb) / a;
    float r = m[0] * c.r + m[1] * c.g + m[2] * c.b + m[3] * a + m[4] / 255.0;
    float g = m[5] * c.r + m[6] * c.g + m[7] * c.b + m[8] * a + m[9] / 255.0;
    float b = m[10] * c.r + m[11] * c.g + m[12] * c.b + m[13] * a + m[14] / 255.0;
    float alpha = m[15] * c.r + m[16] * c.g + m[17] * c.b + m[18] * a + m[19] / 255.0;
    float3 out = clamp(float3(r, g, b), 0.0, 1.0);
    alpha = clamp(alpha, 0.0, 1.0);
    return half4(half3(out * alpha), half(alpha));
}
