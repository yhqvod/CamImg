#include <flutter/runtime_effect.glsl>

// ============================================================
// 几何变形预烘焙（旋转微调 + 梯形透视）
//
// 为什么单独开一个着色器而不是用 canvas 的变换矩阵：
// 实测这个引擎在画布带透视分量时，光栅化结果与 getTransform()
// 报告的不一致（画出来是整体翻转/塌陷的鬼影），改用网格顶点
// (drawVertices) 又会在 Impeller 上出现纹理上下颠倒。这里改成
// 采样时做单应变换：输出每个像素反查源图坐标，一遍过，既精确
// 又不依赖任何画布矩阵或顶点纹理坐标的行为。
//
// uniform 槽位：0,1 = uSize；2..10 = 反向单应的三行（归一化）。
// sampler 0 = 已旋转/翻转好的源图。
// ============================================================

uniform vec2 uSize;      // 0,1  输出画布尺寸
uniform vec3 uRow0;      // 2,3,4
uniform vec3 uRow1;      // 5,6,7
uniform vec3 uRow2;      // 8,9,10
uniform float uDistort;  // 11   镜头径向畸变，正值校正桶形
uniform sampler2D uTex;  // 0

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 v = vec3(uv, 1.0);
  vec3 p = vec3(dot(uRow0, v), dot(uRow1, v), dot(uRow2, v));
  vec2 st = p.xy / (abs(p.z) < 1e-6 ? 1e-6 : p.z);

  // 镜头畸变：在源图坐标上做径向缩放，中心（光轴）不动，越靠边位移越大。
  // 正值把采样点往外推：画面看起来边缘外鼓（桶形），可抵消枕形畸变；
  // 负值把采样点往内收：画面边缘内收（枕形），可抵消广角桶形畸变。
  if (abs(uDistort) > 0.0001) {
    vec2 c = st - vec2(0.5);
    float r2 = dot(c, c);
    st = vec2(0.5) + c * (1.0 + uDistort * r2);
  }

  fragColor = texture(uTex, clamp(st, vec2(0.0), vec2(1.0)));
}
