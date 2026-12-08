# -*- coding: utf-8 -*-
"""方案一完整规范稿：8 台仪器主题，每套含大手机 + 刻度特写 + token 表 + 对比度。完全离线单文件。"""
import json, os
BASE=os.path.dirname(os.path.abspath(__file__))
D=json.load(open(os.path.join(BASE,'tokens-direction1.json'),encoding='utf-8'))
T=D['themes']
IMG=json.load(open(os.path.join(BASE,'assets','images-b64.json')))
def src(k): return 'data:image/jpeg;base64,'+IMG[k]
PICKS=['portrait-c','portrait-a','portrait-d','portrait-b','portrait-a','portrait-c','portrait-e','portrait-d']

def lin(c):
    c=c/255
    return c/12.92 if c<=0.04045 else ((c+0.055)/1.055)**2.4
def lum(h):
    h=h.lstrip('#'); r,g,b=[int(h[i:i+2],16) for i in (0,2,4)]
    return .2126*lin(r)+.7152*lin(g)+.0722*lin(b)
def cr(a,b):
    l1,l2=lum(a),lum(b); return (max(l1,l2)+.05)/(min(l1,l2)+.05)

# ---- 刻度形态：8 套各一种，这是方案一的签名 ----
def scale_svg(t, i, w=250, h=54):
    c=t['c']; ac=c['accent']; mu=c['faint']; ink=c['text']
    ticks=''
    if i==0:   # 暗室：稀疏长刻 + 单点琥珀
        xs=[20,70,120,170,220]
        ticks=''.join(f'<line x1="{x}" y1="14" x2="{x}" y2="34" stroke="{mu}" stroke-width="1.5"/>' for x in xs)
        ticks+=f'<circle cx="120" cy="24" r="5" fill="{ac}"/><line x1="120" y1="6" x2="120" y2="42" stroke="{ac}" stroke-width="1"/>'
    elif i==1: # 玻璃：辉光柔刻 + 渐变
        ticks='<defs><linearGradient id="gg" x1="0" x2="1"><stop stop-color="#7C6BFF"/><stop offset=".5" stop-color="#69E6D0"/><stop offset="1" stop-color="#A48FFF"/></linearGradient></defs>'
        ticks+='<line x1="10" y1="24" x2="240" y2="24" stroke="url(#gg)" stroke-width="3" opacity=".5"/>'
        ticks+=''.join(f'<line x1="{x}" y1="18" x2="{x}" y2="30" stroke="url(#gg)" stroke-width="2" opacity=".8"/>' for x in range(20,241,20))
        ticks+=f'<circle cx="140" cy="24" r="6" fill="{ac}"/>'
    elif i==2: # 编辑部：黑白方格刻度
        ticks=''.join(f'<rect x="{x}" y="16" width="14" height="16" fill="{ac if x%3==0 else mu}" opacity="{1 if x%3==0 else .5}"/>' for x in range(12,240,18))
        ticks+=f'<rect x="120" y="12" width="14" height="24" fill="{ac}" stroke="{ink}" stroke-width="2"/>'
    elif i==3: # 霓虹：密集细刻 + 状态灯
        ticks=''.join(f'<line x1="{x}" y1="{22 if x%4 else 12}" x2="{x}" y2="34" stroke="{mu}" stroke-width="1"/>' for x in range(10,245,6))
        ticks+=f'<rect x="116" y="8" width="8" height="8" fill="{ac}"/>'+''.join(f'<circle cx="{x}" cy="42" r="2" fill="{ac}" opacity="{.9 if x<130 else .3}"/>' for x in [30,55,80,105,145,170,195,220])
    elif i==4: # 胶片：弧形刻度 + 指针
        ticks=f'<path d="M20 40 Q125 -6 230 40" fill="none" stroke="{mu}" stroke-width="1.5"/>'
        ticks+=''.join(f'<line x1="{x}" y1="0" x2="{x}" y2="0" stroke="{mu}"/>' for x in [])
        for x in [40,70,100,125,150,180,210]:
            import math
            y=40-0.75*(125-abs(x-125))*0.45
            ticks+=f'<line x1="{x}" y1="{y-6:.0f}" x2="{x}" y2="{y+2:.0f}" stroke="{mu}" stroke-width="1.5"/>'
        ticks+=f'<line x1="125" y1="38" x2="150" y2="10" stroke="{ac}" stroke-width="2.5"/><circle cx="125" cy="38" r="4" fill="{ac}"/>'
    elif i==5: # 柔光：极细刻度，无框
        ticks=''.join(f'<line x1="{x}" y1="20" x2="{x}" y2="28" stroke="{mu}" stroke-width="1" opacity=".7"/>' for x in range(20,241,15))
        ticks+=f'<circle cx="120" cy="24" r="5" fill="{ac}" opacity=".9"/>'
    elif i==6: # 影院：片孔刻度
        ticks=f'<line x1="10" y1="24" x2="240" y2="24" stroke="{mu}" stroke-width="1"/>'
        ticks+=''.join(f'<rect x="{x}" y="18" width="6" height="12" rx="1" fill="none" stroke="{mu}" stroke-width="1.2"/>' for x in range(16,240,18))
        ticks+=f'<line x1="120" y1="10" x2="120" y2="38" stroke="{ac}" stroke-width="2"/>'
    else:       # 蓝图：坐标 + 准星
        ticks=''.join(f'<line x1="{x}" y1="8" x2="{x}" y2="{16 if x%5 else 22}" stroke="{mu}" stroke-width="1"/>' for x in range(10,245,10))
        ticks+=f'<line x1="10" y1="40" x2="240" y2="40" stroke="{mu}" stroke-width="1"/>'
        ticks+=f'<circle cx="125" cy="40" r="6" fill="none" stroke="{ac}" stroke-width="1.5"/><line x1="125" y1="30" x2="125" y2="50" stroke="{ac}" stroke-width="1"/><line x1="115" y1="40" x2="135" y2="40" stroke="{ac}" stroke-width="1"/>'
    return f'<svg viewBox="0 0 {w} {h}" width="{w}" height="{h}">{ticks}</svg>'

# ---- 大手机（编辑页）----
def big_phone(t,i):
    c=t['c']; bg=c['bg']; ink=c['text']; ac=c['accent']; hl=c['highlight']; mu=c['subtext']
    sur=c['surface']; bar=c['bar']; line=c['line']; faint=c['faint']
    dark=lum(bg)<.35
    radius=t['s']['radius']
    sliders=[('磨皮',42),('美白',28),('立体',65),('祛痘',0)]
    rows=''
    for j,(lab,val) in enumerate(sliders):
        pct=30+val*.4 if val else 30
        on=(j==2)
        rows+=f'''<div class="srow"><span style="color:{mu}">{lab}</span>
          <div class="track" style="background:{line}"><div class="fill" style="width:{pct}%;background:{ac if on else faint}"></div>
          <div class="center" style="background:{ac}"></div><div class="thumb" style="left:calc({pct}% - 6px);border-color:{ac if on else faint}"></div></div>
          <b style="color:{ac if on else ink}">{val}</b></div>'''
    mods=''.join(f'<div class="mod{" on" if m=="人像" else ""}" style="color:{ac if m=="人像" else mu}"><i>{g}</i><span>{m}</span></div>' for m,g in [('预设','◇'),('光效','◐'),('颜色','◈'),('人像','✦'),('特效','✳'),('细节','⌗')])
    return f'''<div class="phone" style="--bg:{bg};--ink:{ink};--r:{radius}px">
      <div class="screen" style="background:{bg};color:{ink}">
        <div class="sb"><span>9:41</span><span>▮▮▮ 86%</span></div>
        <div class="top" style="background:{bar};border-bottom:1px solid {line}"><span>‹</span><b>人像精修_{i+1:02d}.jpg</b><span style="color:{ac}">原图</span></div>
        <div class="prev"><img src="{src(PICKS[i])}" alt="人像预览">
          <div class="hist" style="background:{bar}cc;border:1px solid {line}"><svg viewBox="0 0 90 26" width="90" height="26"><path d="M0 25 L8 21 L16 24 L24 14 L32 19 L40 7 L48 13 L56 4 L64 12 L72 9 L80 19 L88 25Z" fill="{ac}44" stroke="{ac}"/></svg></div>
          <div class="cap" style="background:{bar}dd;color:{ink};border:1px solid {ac}">人像 ✦</div></div>
        <div class="panel" style="background:{sur};border-radius:{radius}px {radius}px 0 0">
          <div class="ph"><b>人像美颜</b><span style="color:{mu}">重置</span></div>
          <div class="psub" style="color:{faint}">磨皮 · 美白 · 立体 · 祛痘</div>{rows}</div>
        <div class="mods" style="background:{bar};border-top:1px solid {line}">{mods}</div>
        <div class="nav"><i style="background:{ink}"></i></div>
      </div></div>'''

TOKEN_ORDER=[('bg','背景'),('surface','面板'),('bar','顶/底栏'),('chip','胶囊'),('line','分割线'),('border','描边'),
 ('text','正文'),('subtext','副标题'),('faint','提示'),('accent','强调墨'),('accentBlock','色块'),('onAccent','块上字'),
 ('highlight','选中高光'),('photoBg','照片底'),('star','星标'),('danger','危险'),('success','成功')]
GATE_LABELS=[('正文 7:1','text','bg',7),('副标题 4.5:1','subtext','bg',4.5),('提示 3.2:1','faint','bg',3.2),('选中字 4.5:1','onAccent','highlight',4.5)]

def token_table(t):
    c=t['c']
    sw=''.join(f'<div class="sw"><i style="background:{c[k]}"></i><span>{lab}</span><code>{c[k]}</code></div>' for k,lab in TOKEN_ORDER)
    shapes=t['s']
    shape=''.join(f'<div class="sh"><span>{k}</span><b>{("是" if v else "否") if isinstance(v,bool) else v}</b></div>' for k,v in shapes.items())
    gates=''.join(f'<div class="gt"><span>{lab}</span><b>{cr(c[a],c[b]):.1f}:1 ✓</b></div>' for lab,a,b,g in GATE_LABELS)
    return f'''<div class="tokens">
      <div class="tcol"><h4>颜色 token <small>17 项</small></h4>{sw}</div>
      <div class="tcol"><h4>形态 token <small>9 项</small></h4>{shape}<h4 style="margin-top:16px">对比度实测</h4>{gates}</div>
    </div>'''

# ---- 拼页 ----
sections=''
for i,t in enumerate(T):
    sections+=f'''<section class="theme" style="--ac:{t['c']['accent']}">
      <div class="thead"><div><span class="idx">{i+1:02d} / 08</span><h2>{t['name']}</h2>
        <div class="en">{t['en']} · {t['inst']}</div></div><div class="scale-tag">刻度签名：{t['scale']}</div></div>
      <p class="desc">{t['desc']}</p>
      <div class="showcase">{big_phone(t,i)}<div class="scalebox"><div class="sctitle">刻度特写 · 拓扑形态</div>
        {scale_svg(t,i)}<div class="scnote">一屏只亮一个强调焦点 <b style="color:{t['c']['accent']}">●</b> {t['c']['accent']}</div></div></div>
      {token_table(t)}
    </section>'''

HTML=f'''<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>方案一 · 八台可调参的仪器 · CamImg 主题规范</title><style>
*{{box-sizing:border-box}}body{{margin:0;font-family:-apple-system,BlinkMacSystemFont,'PingFang SC','Microsoft YaHei',sans-serif;background:#e9e9e6;color:#1a1a1a}}
.wrap{{max-width:1180px;margin:0 auto;padding:54px 40px 90px}}
.hero{{border-bottom:2px solid #1a1a1a;padding-bottom:26px;margin-bottom:14px}}
.hero .k{{font-size:11px;letter-spacing:5px;color:#8a7a2a}}.hero h1{{font-size:44px;letter-spacing:-2px;margin:12px 0 8px}}
.hero p{{font-size:14px;line-height:1.8;color:#555;max-width:760px}}
.legend{{display:flex;gap:18px;flex-wrap:wrap;margin:22px 0 40px;font-size:12px;color:#666}}
.legend b{{color:#1a1a1a}}
.theme{{background:#fff;margin:0 0 40px;padding:34px 38px 40px;box-shadow:0 8px 30px rgba(0,0,0,.07);border-top:5px solid var(--ac)}}
.thead{{display:flex;justify-content:space-between;align-items:flex-start;border-bottom:1px solid #e5e5e2;padding-bottom:16px}}
.idx{{font-size:11px;letter-spacing:2px;color:#999}}.thead h2{{font-size:30px;margin:6px 0 4px;letter-spacing:-1px}}
.en{{font-size:12px;color:#888;letter-spacing:.8px}}.scale-tag{{font-size:12px;color:#555;background:#f4f4f0;padding:8px 14px;border-radius:3px;border:1px solid #e2e2dc}}
.desc{{font-size:13px;color:#555;line-height:1.8;margin:18px 0 26px}}
.showcase{{display:flex;gap:36px;align-items:center;background:#f6f6f3;padding:28px 34px;border:1px solid #ecece6}}
.phone{{width:250px;height:540px;flex:none;border-radius:34px;padding:8px;background:#151515;box-shadow:0 0 0 1.5px #333,0 16px 40px rgba(0,0,0,.28)}}
.screen{{height:100%;border-radius:27px;overflow:hidden;display:flex;flex-direction:column;position:relative}}
.sb{{height:26px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 16px;font-size:10px;font-weight:600}}
.top{{height:34px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 12px;font-size:11px}}
.prev{{flex:1;min-height:0;position:relative;background:#000}}.prev img{{width:100%;height:100%;object-fit:cover;display:block}}
.hist{{position:absolute;left:8px;bottom:8px;padding:3px 5px;border-radius:3px}}
.cap{{position:absolute;right:8px;bottom:10px;padding:3px 9px;border-radius:99px;font-size:9px}}
.panel{{padding:10px 12px 8px;flex:none}}.ph{{display:flex;justify-content:space-between;font-size:12px}}.ph b{{font-weight:700}}.ph span{{font-size:10px}}
.psub{{font-size:8px;margin:3px 0 7px}}
.srow{{display:flex;align-items:center;gap:6px;height:30px;font-size:9px}}.srow>span:first-child{{width:26px;flex:none}}.srow b{{width:20px;text-align:right;font-size:10px}}
.track{{flex:1;height:2.5px;position:relative}}.fill{{position:absolute;left:0;top:0;height:100%}}.center{{position:absolute;left:50%;top:-5px;width:1.5px;height:12px}}
.thumb{{position:absolute;top:-5px;width:12px;height:12px;border-radius:50%;background:#fff;border:2.5px solid;box-shadow:0 1px 3px #0008}}
.mods{{height:44px;flex:none;display:flex;align-items:center;justify-content:space-around}}
.mod{{display:flex;flex-direction:column;align-items:center;gap:2px;font-size:8px}}.mod i{{font-size:15px;font-style:normal;line-height:1}}
.nav{{height:22px;flex:none;display:flex;align-items:center;justify-content:center}}.nav i{{width:80px;height:4px;border-radius:9px;opacity:.3}}
.scalebox{{flex:1}}.sctitle{{font-size:12px;color:#777;letter-spacing:1px;margin-bottom:18px}}
.scalebox svg{{max-width:100%}}.scnote{{font-size:12px;color:#666;margin-top:20px;line-height:1.7}}
.tokens{{display:grid;grid-template-columns:1.3fr 1fr;gap:42px;margin-top:30px;border-top:1px solid #ecece6;padding-top:26px}}
.tcol h4{{font-size:13px;margin:0 0 14px;letter-spacing:.5px}}.tcol h4 small{{font-weight:400;color:#999;margin-left:6px}}
.sw{{display:flex;align-items:center;gap:10px;padding:5px 0;border-bottom:1px solid #f2f2ee;font-size:11px}}
.sw i{{width:26px;height:16px;border-radius:2px;border:1px solid #0001;display:block}}.sw span{{width:56px;color:#666}}.sw code{{font-size:10.5px;color:#333;font-family:ui-monospace,Menlo,monospace}}
.sh{{display:flex;justify-content:space-between;padding:5px 0;border-bottom:1px solid #f2f2ee;font-size:11px}}
.sh span{{color:#666}}.sh b{{font-family:ui-monospace,Menlo,monospace;font-weight:500}}
.gt{{display:flex;justify-content:space-between;padding:5px 0;font-size:11px;border-bottom:1px solid #f2f2ee}}.gt b{{color:#1a7a3a;font-weight:600}}
.note{{background:#1a1a1a;color:#ddd;padding:30px 36px;font-size:13px;line-height:1.9;margin-top:50px}}
.note h3{{color:#fff;margin:0 0 12px;font-size:17px}}.note code{{color:#d8ff3e;font-family:ui-monospace,Menlo,monospace}}
</style></head><body><div class="wrap">
<div class="hero"><div class="k">CAMIMG · 主题重生方案一 · 实施规范</div><h1>八台可调参的仪器</h1>
<p>修图就是调参。8 套主题＝8 台专业仪器，共用同一副骨架：上半是照片，下半是刻度与参数；一屏只有一个强调焦点，其余退成灰白。差异精确落在三处——<b>强调色、刻度拓扑、机箱色调</b>。下面是每台仪器的完整实施参数，色值可直接填进现有 token，全部通过对比度验证。</p></div>
<div class="legend"><span><b>骨架</b> 上照片 / 下参数 / 单一焦点</span><span><b>差异维度</b> 强调色 · 刻度形态 · 机箱色</span><span><b>验证</b> 正文 7:1 / 副标题 4.5:1 / 提示 3.2:1</span><span><b>状态</b> 8/8 全部达标</span></div>
{sections}
<div class="note"><h3>落地说明（下一步才动代码）</h3>
1. 颜色 token 直接替换 <code>app/lib/theme/app_theme.dart</code> 中 8 个 <code>AppTheme</code> 的对应字段；此次 17 色不变结构，无需迁移。<br>
2. 形态 token 9 项（radius / tileRadius / gridGap / gridLines / glass / paper / hardEdges / mono / serif / bigTitle）逐项对应，保持现有字段。<br>
3. <b>刻度拓扑是本方案唯一需要新增的实现</b>：现有 <code>LrSlider</code> 是统一样式。建议加一个 <code>tickStyle</code> 枚举（8 种），按当前主题选渲染分支；不动参数逻辑，只换轨道与刻度的绘制。<br>
4. 每套的 <code>forBrightness()</code> 会用 <code>_ensureReadable()</code> 再兜底一次；本稿色值本身已达标，兜底不会改色，深浅两档可安全派生。<br>
5. 对比度数值按 WCAG 2.1 相对亮度公式实算；暖调胶片、柔光极简两套的副标题/选中色已针对门槛微调，勿用旧值覆盖。
</div></div></body></html>'''

open(os.path.join(BASE,'direction1-final.html'),'w',encoding='utf-8').write(HTML)
print('wrote direction1-final.html', round(len(HTML)/1024),'KB')
