#include <metal_stdlib>
using namespace metal;
struct GlyphInstance { float2 position; uint glyph; uint padding; float4 color; };
struct Uniforms { float2 viewport; float2 cell; };
struct Varying { float4 position [[position]]; float2 texel; float4 color; };
vertex Varying glyphVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                          const device GlyphInstance *instances [[buffer(0)]],
                          constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 vertices[] = {{0,0},{1,0},{0,1},{1,0},{1,1},{0,1}};
    GlyphInstance glyph = instances[instanceID];
    float2 corner = vertices[vertexID];
    float2 pixel = glyph.position + corner * uniforms.cell;
    Varying out;
    out.position = float4(pixel.x / uniforms.viewport.x * 2 - 1, 1 - pixel.y / uniforms.viewport.y * 2, 0, 1);
    out.texel = (float2(glyph.glyph % 16, glyph.glyph / 16) + corner) * uniforms.cell;
    out.color = glyph.color;
    return out;
}
fragment float4 glyphFragment(Varying in [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    // Atlas cells and screen cells have identical integer pixel dimensions: no resampling.
    float alpha = atlas.read(uint2(in.texel)).r;
    return float4(in.color.rgb, alpha);
}
