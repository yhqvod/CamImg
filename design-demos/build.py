# -*- coding: utf-8 -*-
"""生成 CamImg 8 套主题重生设计的三方向高保真展示板（完全离线单文件 HTML）。"""
import json, os, io

BASE = os.path.dirname(os.path.abspath(__file__))
IMG = json.load(open(os.path.join(BASE, 'assets', 'images-b64.json')))

def src(key):
    return 'data:image/jpeg;base64,' + IMG[key]

# 8 套主题的公共身份
BASE_THEMES = [
    dict(id='quietDarkroom', name='静默暗室', en='DARKROOM',   motif='安全灯',   desc='炭黑布景，一束琥珀安全灯'),
    dict(id='liquidGlass',   name='液态玻璃', en='LIQUID',     motif='折射光',   desc='深紫玻璃，蓝紫与薄荷折射'),
    dict(id='swissEditorial',name='编辑部网格', en='GRID',     motif='柠檬绿',   desc='纸白粗线，一抹柠檬绿'),
    dict(id='neonUtility',   name='霓虹工作台', en='UTILITY',  motif='刻度线',   desc='近黑面板，荧光绿刻度'),
    dict(id='neoAnalog',     name='暖调胶片', en='ANALOG',     motif='相纸白',   desc='暖米相纸，橙红印记'),
    dict(id='softLight',     name='柔光极简', en='SOFT',       motif='散射光',   desc='近白卡片，柔和蓝'),
    dict(id='cinematic',     name='影院沉浸', en='CINEMA',     motif='朱红点',   desc='近黑银幕，一记朱红'),
    dict(id='blueprint',     name='蓝图线框', en='BLUEPRINT',  motif='晒图青',   desc='深蓝晒图，青色线框'),
]
PICKS = ['portrait-c','portrait-a','portrait-d','portrait-b','portrait-a','portrait-c','portrait-e','portrait-d']

# 每方向：paper/ink/accent/highlight/surface/bar/muted + 形态
DIR1 = [  # 仪表：强调色取自每套原本的 highlight
    ('#0B0C0E','#F3F2EE','#E8A34A','#E8A34A','#191B1E','#101112','#8B8F94','6','2'),
    ('#15142B','#F6F4FF','#A48FFF','#7C6BFF','#232047','#1A1836','#9C96C8','22','16'),
    ('#F3F1EA','#111111','#111111','#D8FF3E','#FFFFFF','#111111','#6A6862','2','0'),
    ('#0E110F','#E9EFE7','#B8FF2E','#B8FF2E','#1A201B','#141814','#89968A','2','0'),
    ('#F3EADB','#2B211B','#C2522B','#E2673C','#FBF6EC','#E8DCC8','#8C7A66','8','6'),
    ('#FAFAF8','#1B1F26','#3B5BDB','#3B5BDB','#FFFFFF','#FFFFFF','#8B95A5','18','14'),
    ('#08090A','#F5F1E9','#FF4D3D','#FF4D3D','#17181A','#0C0D0E','#777875','2','0'),
    ('#0B1E33','#E8F3F7','#35D0E0','#35D0E0','#102942','#0D2439','#6FA6BC','0','0'),
]
DIR2 = [  # 编辑式阅读：纸 / 墨 / 一个强调色，共用严格网格
    ('#131313','#EDE9DF','#E0B472','#E0B472','#1D1D1D','#0E0E0E','#9A968C','2','0','炭黑相纸'),
    ('#E9E4F2','#2A2240','#6C5CE7','#6C5CE7','#F4F0FA','#DCD3EC','#887E9E','3','2','硫酸纸'),
    ('#F3F1EA','#111111','#111111','#B8E02A','#FFFFFF','#111111','#6A6862','2','0','新闻纸'),
    ('#101410','#E6F0DF','#A6E22E','#A6E22E','#171E17','#0B0F0B','#7E9276','2','0','荧光纸'),
    ('#F3EADB','#2B211B','#C2522B','#D96A3C','#FBF6EC','#E8DCC8','#8C7A66','6','4','相纸'),
    ('#F7F8FA','#1B1F26','#3B5BDB','#3B5BDB','#FFFFFF','#EDF1F6','#8B95A5','8','6','铜版纸'),
    ('#0B0B0C','#F2EDE4','#E0483A','#E0483A','#161617','#080808','#8A867E','2','0','剧照纸'),
    ('#0C2038','#DCECF3','#3FBBD0','#3FBBD0','#102942','#091A2C','#7FA8BC','2','0','蓝晒纸'),
]
DIR3 = [  # 光：唯一变量是环境光，界面极度退后
    dict(glow='#E8A34A', tint='#1A1206', ink='#F3EAD8', accent='#E8A34A', name='暗房安全灯'),
    dict(glow='#8E7BFF', tint='#16122E', ink='#F0ECFF', accent='#A48FFF', name='紫蓝折射光'),
    dict(glow='#D8FF3E', tint='#141710', ink='#F2F5E6', accent='#D8FF3E', name='冷白日光灯'),
    dict(glow='#B8FF2E', tint='#0B1008', ink='#EAF5DF', accent='#B8FF2E', name='荧光绿工作灯'),
    dict(glow='#E8965A', tint='#1E1208', ink='#FBF0E2', accent='#E2673C', name='钨丝暖光'),
    dict(glow='#9DBCF5', tint='#0E1420', ink='#F2F6FF', accent='#7A9CE8', name='柔白散射光'),
    dict(glow='#FF4D3D', tint='#1E0A08', ink='#FFF0EC', accent='#FF4D3D', name='影院朱红'),
    dict(glow='#35D0E0', tint='#061A26', ink='#E4F7FA', accent='#35D0E0', name='晒图冷光'),
]

FRAME_CSS = """
.phone{position:relative;width:300px;height:650px;border-radius:38px;padding:9px;background:#141414;
 box-shadow:0 0 0 1.5px #313131,0 18px 44px rgba(0,0,0,.42),inset 0 0 0 1px #0a0a0a;flex:none}
.phone::before{content:'';position:absolute;top:17px;left:50%;transform:translateX(-50%);width:11px;height:11px;
 border-radius:50%;background:#000;z-index:9;box-shadow:0 0 0 2px #1d1d1d}
.screen{position:relative;width:100%;height:100%;border-radius:30px;overflow:hidden;display:flex;flex-direction:column}
.statusbar{height:30px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 20px;
 font-size:11px;font-weight:600;z-index:8;letter-spacing:.2px}
.statusbar .icons{display:flex;gap:5px;align-items:center;opacity:.9}
.appbody{flex:1;min-height:0;display:flex;flex-direction:column}
.navbar{height:24px;flex:none;display:flex;align-items:center;justify-content:center}
.navbar i{display:block;width:92px;height:4px;border-radius:9px;opacity:.32}
"""

def statusbar(ink, dark):
    bar = 'rgba(255,255,255,' if dark else 'rgba(0,0,0,'
    return f"""<div class="statusbar" style="color:{ink}">
      <span>9:41</span><div class="icons">
      <svg width="13" height="10" viewBox="0 0 14 10" fill="currentColor"><rect x="0" y="6" width="2" height="4" rx=".5"/><rect x="4" y="4" width="2" height="6" rx=".5"/><rect x="8" y="2" width="2" height="8" rx=".5"/><rect x="12" y="0" width="2" height="10" rx=".5"/></svg>
      <svg width="13" height="10" viewBox="0 0 14 10" fill="none"><path d="M7 9a1 1 0 100-2 1 1 0 000 2z" fill="currentColor"/><path d="M3 6a5 5 0 018 0" stroke="currentColor" stroke-width="1.2"/></svg>
      <span style="width:19px;height:9px;border:1.3px solid currentColor;border-radius:2px;padding:1px;display:inline-block"><span style="display:block;width:72%;height:100%;background:currentColor;border-radius:1px"></span></span>
      </div></div>"""

def nav(ink):
    return f'<div class="navbar"><i style="background:{ink}"></i></div>'

# ---------- 方向一：Halide 式仪表 ----------
def phone1(t, i):
    bg,ink,accent,hl,surface,bar,muted,radius,tile = t
    th = dict(zip(['bg','ink','accent','hl','surface','bar','muted','radius','tile'],t))
    pic = src(PICKS[i])
    sliders = [('磨皮','42'),('美白','28'),('立体','65'),('祛痘','0')]
    rows=''
    for j,(lab,val) in enumerate(sliders):
        pct = 30+int(val)*0.4 if val!='0' else 30
        on = j==2
        rows += f"""<div class="srow" data-val="{val}" data-pct="{pct}">
          <span class="slab" style="color:{muted}">{lab}</span>
          <div class="strack" style="background:{muted}33">
            <div class="ticks" style="background:repeating-linear-gradient(90deg,{muted}66 0 1px,transparent 1px 9px)"></div>
            <div class="sfill" style="background:{accent if on else muted}"></div>
            <div class="scenter" style="background:{accent}"></div>
            <div class="thumb" style="border-color:{accent if on else muted}"></div>
          </div><span class="sval" style="color:{accent if on else ink}">{val}</span></div>"""
    mods=[('预设','◇'),('光效','◐'),('颜色','◈'),('人像','✦'),('特效','✳'),('细节','⌗')]
    mb=''.join(f'<div class="mod{" on" if m=="人像" else ""}" data-mod="{m}" style="--ac:{accent};color:{accent if m=="人像" else muted}"><b>{g}</b><span>{m}</span></div>' for m,g in mods)
    dark = i in (0,1,3,6,7)
    return f"""<div class="phone" data-i="{i}" style="--accent:{accent};--ink:{ink};--bg:{bg};--surface:{surface};--bar:{bar};--muted:{muted};--hl:{hl};--r:{radius}px">
    <div class="screen" style="background:{bg}">
      {statusbar(ink,dark)}
      <div class="appbody">
        <div class="d1top" style="background:{bar};color:{ink};border-bottom:1px solid {muted}33">
          <span class="back">‹</span><span class="fname">人像精修_0{i+1}.jpg</span>
          <span class="topacts">◫ ⋯ <b style="color:{accent}">原图</b></span></div>
        <div class="d1preview">
          <img src="{pic}" alt="人像修图预览">
          <div class="d1hist" style="border-color:{muted}44;background:{bar}bb">
            <svg viewBox="0 0 120 36" width="120" height="36"><path d="M0 34 L8 30 L16 33 L24 20 L32 26 L40 10 L48 18 L56 6 L64 16 L72 12 L80 24 L88 18 L96 29 L104 26 L112 33 L120 34Z" fill="{accent}44" stroke="{accent}" stroke-width="1"/></svg>
            <span style="color:{muted};font-size:9px">RGB</span></div>
          <div class="d1cap" style="background:{bar}cc;color:{ink};border:1px solid {accent}88">人像 ✦</div>
        </div>
        <div class="d1panel" style="background:{surface};border-radius:{radius}px {radius}px 0 0">
          <div class="d1ph" style="color:{ink}"><span>人像美颜</span><span style="color:{muted}">重置</span></div>
          <div class="d1subs" style="color:{muted}">磨皮 · 美白 · 立体 · 祛痘</div>
          {rows}
        </div>
        <div class="d1mods" style="background:{bar};border-top:1px solid {muted}33">{mb}</div>
      </div>
      {nav(ink)}
    </div></div>"""

# ---------- 方向二：编辑式阅读 ----------
def phone2(t, i):
    paper,ink,accent,hl,surface,bar,muted,radius,tile,stock = t
    pic = src(PICKS[i])
    rows=[('磨皮','42'),('美白','28'),('立体','65'),('祛痘','0')]
    sl=''
    for j,(lab,val) in enumerate(rows):
        pct=30+int(val)*.4 if val!='0' else 30
        on=j==2
        sl+=f"""<div class="srow e2row" data-val="{val}"><span class="slab">{lab}</span>
          <div class="strack e2track"><div class="sfill" style="width:{pct}%;background:{accent if on else muted}"></div>
          <div class="thumb e2thumb" style="left:calc({pct}% - 5px);border-color:{ink}"></div></div>
          <span class="sval" style="color:{accent if on else ink}">{val}</span></div>"""
    dark = i in (0,3,6,7)
    return f"""<div class="phone" data-i="{i}" style="--paper:{paper};--ink:{ink};--accent:{accent};--muted:{muted};--surface:{surface};--bar:{bar}">
    <div class="screen" style="background:{paper};color:{ink}">
      {statusbar(ink,dark)}
      <div class="appbody">
        <div class="e2head">
          <div class="e2rule" style="background:{ink}"></div>
          <div class="e2title">人像精修 <span style="float:right;font-size:9px;letter-spacing:2px;color:{muted}">FIG. {i+1:02d}</span></div>
          <div class="e2sub" style="color:{muted}">{stock} · 柔光人像 · 已编辑</div>
        </div>
        <div class="e2fig"><img src="{pic}" alt="人像样片"><div class="e2folio" style="color:{paper}">{i+1:02d}</div></div>
        <div class="e2cap" style="color:{muted}">磨皮 · 美白 · 立体 · 祛痘 <span style="float:right;color:{accent}">调参记录</span></div>
        <div class="e2panel" style="border-top:1px solid {ink}33">{sl}</div>
        <div class="e2foot" style="border-top:1px solid {ink}22;color:{muted}">
          <span class="on" style="color:{ink};border-bottom:2px solid {accent}">人像</span><span>光效</span><span>颜色</span><span>预设</span>
        </div>
      </div>{nav(ink)}
    </div></div>"""

# ---------- 方向三：光 ----------
def phone3(d, i):
    pic=src(PICKS[i])
    return f"""<div class="phone p3phone" data-i="{i}" style="--glow:{d['glow']};--tint:{d['tint']};--p3ink:{d['ink']};--p3ac:{d['accent']}">
    <div class="screen" style="background:{d['tint']};color:{d['ink']}">
      {statusbar(d['ink'],True)}
      <div class="appbody p3body">
        <div class="p3top"><span>‹</span><span style="font-size:10px;letter-spacing:1.5px">人像 · {d['name']}</span><span>⋯</span></div>
        <div class="p3stage"><img src="{pic}" alt="人像预览"></div>
        <div class="p3ctl">
          <div class="p3tit"><span>磨皮</span><b style="color:{d['accent']}">42</b></div>
          <div class="p3line"><div class="p3fill" style="width:42%;background:{d['accent']}"></div><div class="p3dot" style="left:42%;background:{d['accent']}"></div></div>
          <div class="p3mods"><span class="on" style="color:{d['accent']}">人像</span><span>光效</span><span>颜色</span><span>细节</span></div>
        </div>
      </div>{nav(d['ink'])}
    </div></div>"""

BASE_SLIDER = """
.srow{display:flex;align-items:center;gap:7px;height:36px;font-size:10px}
.slab{width:30px;flex:none}
.strack{flex:1;height:2.5px;position:relative;border-radius:2px}
.strack .sfill{position:absolute;left:0;top:0;height:100%;width:30%;opacity:.85}
.strack .scenter{position:absolute;left:50%;top:-5px;width:1.5px;height:12px;opacity:.7}
.strack .thumb{position:absolute;left:calc(30% - 6px);top:-5px;width:12px;height:12px;border-radius:50%;
 background:#fff;border:2.5px solid;box-shadow:0 1px 4px rgba(0,0,0,.5);cursor:grab}
.sval{width:24px;text-align:right;font-variant-numeric:tabular-nums;font-weight:600}
"""

D1_CSS = BASE_SLIDER + """
.d1top{height:38px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 12px;font-size:11px}
.d1top .back{font-size:20px;line-height:1}.d1top .fname{opacity:.85;font-size:10px}
.d1top .topacts{font-size:12px;letter-spacing:1px}.d1top .topacts b{font-size:10px;letter-spacing:0}
.d1preview{position:relative;flex:1;min-height:0;overflow:hidden;background:#000}
.d1preview img{width:100%;height:100%;object-fit:cover;display:block}
.d1hist{position:absolute;left:10px;bottom:10px;padding:4px 6px;border-radius:4px;display:flex;align-items:center;gap:5px}
.d1cap{position:absolute;right:10px;bottom:12px;padding:4px 10px;border-radius:999px;font-size:10px}
.d1panel{padding:10px 14px 8px;flex:none}
.d1ph{display:flex;justify-content:space-between;font-size:12px;font-weight:700;letter-spacing:.5px}
.d1ph span:last-child{font-size:10px;font-weight:500}
.d1subs{font-size:9px;margin:3px 0 6px;letter-spacing:.5px}
.d1mods{height:50px;flex:none;display:flex;align-items:center;justify-content:space-around}
.mod{display:flex;flex-direction:column;align-items:center;gap:2px;font-size:9px;min-width:42px}
.mod b{font-size:17px;line-height:1;font-weight:400}.mod.on{opacity:1}
"""

D2_CSS = BASE_SLIDER + """
.e2head{padding:10px 16px 6px;flex:none}
.e2rule{height:2px;width:100%;margin-bottom:8px}
.e2title{font-size:19px;font-weight:800;letter-spacing:-.5px}
.e2sub{font-size:9px;margin-top:3px;letter-spacing:.4px}
.e2fig{position:relative;margin:2px 16px 0;flex:none;height:228px;overflow:hidden}
.e2fig img{width:100%;height:100%;object-fit:cover;filter:saturate(.88) contrast(1.03);display:block}
.e2folio{position:absolute;right:8px;bottom:6px;font-size:22px;font-weight:800;opacity:.7;font-variant-numeric:tabular-nums}
.e2cap{font-size:9px;margin:6px 16px;letter-spacing:.4px;flex:none}
.e2panel{padding:4px 16px 6px;flex:none}
.e2row{height:32px}.e2track{height:1.5px}.e2thumb{width:10px;height:10px;top:-4px;background:var(--paper)}
.e2foot{height:38px;flex:none;display:flex;align-items:center;justify-content:space-around;font-size:10px;margin-top:auto}
.e2foot span{padding:10px 2px}
"""

D3_CSS = """
.p3phone{box-shadow:0 0 0 1.5px #2a2a2a,0 18px 44px rgba(0,0,0,.5),0 0 70px -10px var(--glow)}
.p3body{padding:0 0 0}
.p3top{height:40px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 16px;font-size:15px;opacity:.92}
.p3stage{flex:1;min-height:0;margin:0 14px;position:relative;overflow:hidden;border-radius:3px}
.p3stage img{width:100%;height:100%;object-fit:cover;display:block;filter:saturate(.82) contrast(1.05)}
.p3stage::after{content:'';position:absolute;inset:0;background:radial-gradient(ellipse at 50% 35%,transparent 30%,var(--tint) 125%);opacity:.8;pointer-events:none}
.p3ctl{padding:14px 20px 6px;flex:none}
.p3tit{display:flex;justify-content:space-between;font-size:11px;letter-spacing:.5px;opacity:.9}
.p3tit b{font-variant-numeric:tabular-nums}
.p3line{height:2px;background:var(--p3ink);opacity:.55;position:relative;margin:12px 0 18px}
.p3fill{height:2px}.p3dot{position:absolute;top:-5px;width:12px;height:12px;border-radius:50%;opacity:1}
.p3mods{display:flex;justify-content:space-between;font-size:10px;letter-spacing:.5px;opacity:.7}
.p3mods .on{opacity:1}
"""

BOARD_CSS = {
1: """
.bg{background:#161718;background-image:linear-gradient(#ffffff08 1px,transparent 1px),linear-gradient(90deg,#ffffff08 1px,transparent 1px);background-size:22px 22px}
.board{max-width:1320px;margin:0 auto;padding:50px 40px 70px}
.hd{color:#f2f2ee}.hd .kick{font-size:11px;letter-spacing:5px;color:#E8A34a;text-transform:uppercase}
.hd h1{font-size:40px;letter-spacing:-1.6px;margin:10px 0 6px;font-weight:800}
.hd p{font-size:13px;color:#9a9a94;max-width:640px;line-height:1.7}
.hero{display:flex;justify-content:center;margin:38px 0 10px}
.hero .cell{text-align:center}
.cell .lab{color:#e6e5df;font-size:13px;margin-top:10px}
.cell .lab small{display:block;color:#7e7e78;font-size:10px;margin-top:3px}
.grid{display:grid;grid-template-columns:repeat(4,1fr);gap:34px 20px;margin-top:30px;justify-items:center}
.cell{text-align:center}
.sw{display:inline-flex;gap:3px;margin-top:6px}
.sw i{width:15px;height:6px;border-radius:2px;display:block}
.hero .phone{transform:scale(1.12);transform-origin:bottom center;margin-bottom:14px}
""",
2: """
.bg{background:#DCD8CF;background-image:repeating-linear-gradient(0deg,#00000006 0 1px,transparent 1px 5px)}
.sheet{max-width:1320px;margin:34px auto;padding:46px 52px 60px;background:#F8F6F0;box-shadow:0 22px 70px rgba(40,34,24,.18);border:1px solid #c9c3b6}
.hd{color:#231f19;border-bottom:2px solid #231f19;padding-bottom:18px}
.hd .kick{font-size:10px;letter-spacing:4px;color:#8a7c66}
.hd h1{font-family:Georgia,'Songti SC',serif;font-size:38px;margin:8px 0 4px;font-weight:700;letter-spacing:-.5px}
.hd p{font-size:12px;color:#7c7468;max-width:640px;line-height:1.7}
.grid{display:grid;grid-template-columns:repeat(4,1fr);gap:26px 18px;margin-top:36px;justify-items:center}
.cell{text-align:center}
.cell .no{font-family:Georgia,serif;font-size:11px;color:#9d9382;letter-spacing:2px;margin-bottom:7px;text-align:left;width:100%}
.lab{font-family:Georgia,'Songti SC',serif;font-size:14px;color:#231f19;margin-top:12px}
.lab span{font-family:-apple-system,sans-serif;font-size:10px;color:#9d9382;margin-left:5px}
.sw{display:inline-flex;gap:3px;margin-top:6px}.sw i{width:14px;height:5px;display:block}
""",
3: """
.bg{background:#0a0a0b}
.board{max-width:1320px;margin:0 auto;padding:54px 40px 80px}
.hd{color:#f2f0ea}.hd .kick{font-size:11px;letter-spacing:5px;color:#8f8f8a}
.hd h1{font-size:40px;letter-spacing:-1.6px;margin:10px 0 6px;font-weight:700}
.hd p{font-size:13px;color:#8f8f8a;max-width:620px;line-height:1.7}
.lights{display:grid;grid-template-columns:repeat(4,1fr);gap:64px 30px;margin-top:60px;justify-items:center}
.light{position:relative;text-align:center}
.light::before{content:'';position:absolute;left:50%;top:20px;transform:translateX(-50%);width:260px;height:260px;
 background:radial-gradient(circle,var(--glow) 0%,transparent 68%);opacity:.26;pointer-events:none}
.light .lab{position:relative;color:#d8d6d0;font-size:12px;margin-top:16px;letter-spacing:.5px}
.light .lab small{display:block;color:#74746e;font-size:10px;margin-top:3px}
.light .sw{display:inline-flex;gap:3px;margin-top:7px}.light .sw i{width:15px;height:5px;display:block}
"""
}

HEAD = """<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>__TITLE__ · CamImg 主题重生设计</title>
<style>*{box-sizing:border-box}body{margin:0;font-family:-apple-system,BlinkMacSystemFont,'PingFang SC','Microsoft YaHei',sans-serif}
""" + FRAME_CSS + "\n__BOARDCSS__\n__DIRCSS__\n</style></head><body><div class='bg'>__BODY__</div>\n</body></html>"

def head(title,boardcss,dircss,body):
    return HEAD.replace('__TITLE__',title).replace('__BOARDCSS__',boardcss).replace('__DIRCSS__',dircss).replace('__BODY__',body)


def build1():
    hd="""<div class="hd"><div class="kick">DIRECTION 01 / INSTRUMENT</div>
    <h1>八台可调参的仪器</h1><p>修图就是调参。把每一套主题做成一台专业仪器：上半是照片，下半是刻度与参数；一屏只有一个强调焦点，其余退成灰白。8 台仪器共用这套骨架，差异落在刻度形态与强调色上。</p></div>"""
    names=['静默暗室','液态玻璃','编辑部网格','霓虹工作台','暖调胶片','柔光极简','影院沉浸','蓝图线框']
    subs=['安全灯琥珀 · 细刻度','蓝紫折射 · 柔刻度','柠檬绿 · 硬边刻度','荧光绿 · 密集刻度',
          '橙红 · 相纸面板','柔蓝 · 细线刻度','朱红 · 电影刻度','晒图青 · 坐标刻度']
    def cell(i):
        t=DIR1[i]
        sw=''.join('<i style="background:%s"></i>'%c for c in t[:4])
        return ('<div class="cell">'+phone1(t,i)+'<div class="lab">'+str(i+1).zfill(2)+' '+names[i]
                +'<small>'+subs[i]+'</small></div><div class="sw">'+sw+'</div></div>')
    body='<div class="board">'+hd+'<div class="hero">'+cell(0)+'</div><div class="grid">'+         ''.join(cell(i) for i in range(1,8))+'</div></div>'
    html=head('方向一 · 仪器',BOARD_CSS[1],D1_CSS,body)
    html=html.replace('</body>',JS+'</body>')
    return html

def build2():
    hd="""<div class="hd"><div class="kick">DIRECTION 02 / EDITORIAL</div>
    <h1>八种纸上的样片</h1><p>一套版式骨架，八种承载影像的纸：炭黑相纸、硫酸纸、新闻纸、荧光纸、暖调相纸、铜版纸、剧照纸、蓝晒纸。版心与网格严格不变，主题只换纸色、墨色与一个强调色。</p></div>"""
    grid='<div class="grid">'
    for i,t in enumerate(DIR2):
        th=BASE_THEMES[i]
        grid+=f'<div class="cell"><div class="no">PLATE {i+1:02d} / 08 · {th["motif"]}</div>'+phone2(t,i)+\
            f'<div class="lab">{th["name"]}<span>{t[9]}</span></div><div class="sw">'+\
            ''.join(f'<i style="background:{c}"></i>' for c in t[:4])+'</div></div>'
    grid+='</div>'
    return head('方向二 · 样片册',BOARD_CSS[2],D2_CSS,'<div class="sheet">'+hd+grid+'</div>')

def build3():
    hd="""<div class="hd"><div class="kick">DIRECTION 03 / LIGHT</div>
    <h1>八种光，界面退到只剩光</h1><p>修图是看照片的动作，界面该把注意力让出去。八套主题不是八种皮肤，而是八盏不同的灯：安全灯、折射光、日光灯、荧光灯、钨丝灯、散射光、朱红、冷光。骨架不变，唯一变量是光色。</p></div>"""
    lights='<div class="lights">'
    for i,d in enumerate(DIR3):
        lights+=f'<div class="light" style="--glow:{d["glow"]}">'+phone3(d,i)+\
            f'<div class="lab">{BASE_THEMES[i]["name"]}<small>{d["name"]}</small><span class="sw">'+\
            ''.join(f'<i style="background:{c}"></i>' for c in [d['tint'],d['ink'],d['glow'],d['accent']])+'</span></div></div>'
    lights+='</div>'
    html=head('方向三 · 光',BOARD_CSS[3],D3_CSS,hd+lights)
    html=html.replace('</body>',JS+'</body>')
    return html

JS = """
<script>
// 滑杆拖动（方向一、二通用）：改百分比与读数
document.addEventListener('pointerdown',function(e){
  var row=e.target.closest('.srow'); if(!row) return;
  var track=row.querySelector('.strack'); if(!track||e.target.closest('.mod')) return;
  function move(ev){
    var r=track.getBoundingClientRect();
    var p=Math.max(0,Math.min(1,(ev.clientX-r.left)/r.width));
    row.style.setProperty('--drag-pct',(p*100)+'%');
    var v=Math.round(p*100);
    var val=row.querySelector('.sval'); if(val) val.textContent=v;
    var th=row.querySelector('.thumb'); if(th) th.style.left='calc('+(p*100)+'% - 6px)';
    var fi=row.querySelector('.sfill'); if(fi) fi.style.width=(p*100)+'%';
  }
  move(e);
  window.addEventListener('pointermove',move);
  window.addEventListener('pointerup',function up(){window.removeEventListener('pointermove',move);window.removeEventListener('pointerup',up);});
});
// 模块 tab：切换高亮
document.querySelectorAll('.mod,.e2foot span,.p3mods span').forEach(function(el){
  el.style.cursor='pointer';
  el.addEventListener('click',function(){
    var sibs=el.parentElement.querySelectorAll('.mod,.e2foot span,.p3mods span');
    sibs.forEach(function(s){s.classList.remove('on');s.style.color='';});
    el.classList.add('on');
  });
});
</script>
"""

for n,fn in [(1,build1),(2,build2),(3,build3)]:
    h=fn()
    p=os.path.join(BASE,f'dir-{n}.html')
    open(p,'w',encoding='utf-8').write(h)
    print('wrote',p,round(len(h)/1024),'KB')
