# -*- coding: utf-8 -*-
"""方案一：8 台仪器主题的 token 定义 + WCAG 对比度验证 + 规范稿数据。"""
import json

def lin(c):
    c=c/255
    return c/12.92 if c<=0.04045 else ((c+0.055)/1.055)**2.4
def lum(hexs):
    h=hexs.lstrip('#'); r,g,b=[int(h[i:i+2],16) for i in (0,2,4)]
    return 0.2126*lin(r)+0.7152*lin(g)+0.0722*lin(b)
def cr(a,b):
    l1,l2=lum(a),lum(b); hi,lo=max(l1,l2),min(l1,l2)
    return (hi+0.05)/(lo+0.05)

# 8 台仪器：id / 名字 / 仪器身份 / 刻度签名 / 20色token / 9形态token
THEMES=[
 dict(id='quietDarkroom',name='静默暗室',en='SAFELIGHT METER',inst='暗房安全灯计时器',scale='单点琥珀 · 稀疏长刻',
  desc='炭黑机箱，一束琥珀安全灯标出当前旋钮。刻度稀疏、读数克制，像暗房里唯一亮着的那盏灯。',
  c=dict(bg='#0B0C0E',surface='#191B1E',bar='#101112',chip='#222428',line='#2A2C30',border='#3A3D42',
         text='#F5F4F0',subtext='#8B8F94',faint='#6C7075',accent='#E8A34A',accentBlock='#E8A34A',
         onAccent='#101010',highlight='#E8A34A',photoBg='#151618',star='#FFC53D',danger='#FF6B6B',success='#5BD18A'),
  s=dict(radius=20,tileRadius=2,gridGap=2,gridLines=False,glass=False,paper=False,hardEdges=False,mono=False,serif=False,bigTitle=False)),
 dict(id='liquidGlass',name='液态玻璃',en='SPECTRUM ANALYZER',inst='频谱分析仪',scale='辉光柔刻 · 渐变刻度',
  desc='深紫玻璃罩下，蓝紫与薄荷的频谱在流动。刻度带辉光，读数浮在折射光上，没有硬分割线。',
  c=dict(bg='#15142B',surface='#232047',bar='#1A1836',chip='#2E2A55',line='#3B356B',border='#4A4382',
         text='#F6F4FF',subtext='#C9C4E8',faint='#9C96C8',accent='#A48FFF',accentBlock='#7C6BFF',
         onAccent='#15142B',highlight='#A48FFF',photoBg='#1C1A3B',star='#FFC53D',danger='#FF8A7A',success='#69E6D0'),
  s=dict(radius=22,tileRadius=16,gridGap=8,gridLines=False,glass=True,paper=False,hardEdges=False,mono=False,serif=False,bigTitle=False)),
 dict(id='swissEditorial',name='编辑部网格',en='PRINT PROOF READER',inst='印刷打样对位仪',scale='黑白硬边 · 方格刻度',
  desc='纸白底、粗黑对位线，柠檬绿是唯一的套准标记。刻度是印刷方格，读数像打样稿上的编号。',
  c=dict(bg='#F3F1EA',surface='#FFFFFF',bar='#111111',chip='#E5E3DB',line='#C9C7BF',border='#111111',
         text='#111111',subtext='#6A6862',faint='#6A6862',accent='#111111',accentBlock='#D8FF3E',
         onAccent='#111111',highlight='#D8FF3E',photoBg='#E5E3DB',star='#111111',danger='#D0342C',success='#2F7D4F'),
  s=dict(radius=2,tileRadius=0,gridGap=5,gridLines=False,glass=False,paper=False,hardEdges=True,mono=True,serif=False,bigTitle=True)),
 dict(id='neonUtility',name='霓虹工作台',en='LOGIC ANALYZER',inst='逻辑分析仪',scale='荧光密集 · 状态灯刻度',
  desc='近黑机箱上，荧光绿的方波与状态灯跳动。刻度密到像逻辑分析仪的通道，等宽数字一个个对齐。',
  c=dict(bg='#0E110F',surface='#1A201B',bar='#141814',chip='#232A24',line='#2A312B',border='#3A433B',
         text='#E9EFE7',subtext='#9BA79A',faint='#89968A',accent='#B8FF2E',accentBlock='#B8FF2E',
         onAccent='#0E110F',highlight='#B8FF2E',photoBg='#171C18',star='#FFD66B',danger='#FF7A45',success='#5BD18A'),
  s=dict(radius=2,tileRadius=0,gridGap=3,gridLines=False,glass=False,paper=False,hardEdges=True,mono=True,serif=False,bigTitle=False)),
 dict(id='neoAnalog',name='暖调胶片',en='EXPOSURE METER',inst='胶片测光表',scale='橙红指针 · 弧形刻度',
  desc='暖米相纸面板，橙红指针在弧形刻度上摆动。衬线数字像老测光表的窗格，橙红像暗房安全灯。',
  c=dict(bg='#F3EADB',surface='#FBF6EC',bar='#E8DCC8',chip='#EDE1CD',line='#D9CAB4',border='#C9B79E',
         text='#2B211B',subtext='#72604C',faint='#72604C',accent='#B4461F',accentBlock='#E2673C',
         onAccent='#FFFFFF',highlight='#B8431A',photoBg='#E8DCC8',star='#B4461F',danger='#A8332B',success='#3F6E3D'),
  s=dict(radius=8,tileRadius=6,gridGap=9,gridLines=False,glass=False,paper=True,hardEdges=False,mono=False,serif=True,bigTitle=False)),
 dict(id='softLight',name='柔光极简',en='LAB READOUT',inst='实验室读数仪',scale='柔蓝极细 · 无框刻度',
  desc='近白台面，极细的柔蓝刻度几乎看不见，只在读数处轻轻亮起。没有硬线，靠极浅层次托起面板。',
  c=dict(bg='#FAFAF8',surface='#FFFFFF',bar='#FFFFFF',chip='#EDF1F6',line='#E4E9F0',border='#D7DEE9',
         text='#1B1F26',subtext='#5C6B80',faint='#5C6B80',accent='#2E4FB8',accentBlock='#3B5BDB',
         onAccent='#FFFFFF',highlight='#3B5BDB',photoBg='#EDF1F6',star='#9A6E00',danger='#C43535',success='#237A51'),
  s=dict(radius=18,tileRadius=14,gridGap=10,gridLines=False,glass=False,paper=False,hardEdges=False,mono=False,serif=False,bigTitle=False)),
 dict(id='cinematic',name='影院沉浸',en='COLOR GRADING CONSOLE',inst='电影调色台',scale='朱红电影 · 片孔刻度',
  desc='近黑银幕前，极细暖白字和一排朱红刻线。刻度带着电影胶片齿孔的节奏，一屏只亮一处朱红。',
  c=dict(bg='#08090A',surface='#17181A',bar='#0C0D0E',chip='#1D1F20',line='#2A2C2E',border='#3A3C3E',
         text='#F5F1E9',subtext='#A6A5A0',faint='#8A8984',accent='#FF5545',accentBlock='#FF4D3D',
         onAccent='#08090A',highlight='#FF4D3D',photoBg='#101112',star='#FFD66B',danger='#FF6B6B',success='#5BD18A'),
  s=dict(radius=2,tileRadius=0,gridGap=4,gridLines=False,glass=False,paper=False,hardEdges=False,mono=True,serif=False,bigTitle=True)),
 dict(id='blueprint',name='蓝图线框',en='OSCILLOSCOPE',inst='示波器 / 坐标测量仪',scale='青色坐标 · 准星刻度',
  desc='深蓝晒图纸，青色线框与坐标网格铺满。刻度就是示波器的横纵轴，等宽读数像测量坐标。',
  c=dict(bg='#0B1E33',surface='#102942',bar='#0D2439',chip='#14304A',line='#1E4A63',border='#2C6280',
         text='#E8F3F7',subtext='#9FD8E8',faint='#8ABFD2',accent='#35D0E0',accentBlock='#35D0E0',
         onAccent='#0B1E33',highlight='#35D0E0',photoBg='#0E2540',star='#FFD66B',danger='#FF9A6C',success='#5BD18A'),
  s=dict(radius=0,tileRadius=0,gridGap=6,gridLines=True,glass=False,paper=False,hardEdges=True,mono=True,serif=False,bigTitle=False)),
]

# 门槛：正文7 / 副标题4.5 / 提示3.2 / 强调3.0
GATES=[('正文 text/bg','text','bg',7.0),('副标题 subtext/bg','subtext','bg',4.5),
       ('提示 faint/bg','faint','bg',3.2),('强调 accent/surface','accent','surface',3.0),
       ('选中字 onAccent/highlight','onAccent','highlight',4.5)]
print('=== WCAG 对比度验证（方案一 8 台仪器）===')
allok=True
for t in THEMES:
    c=t['c']; fails=[]
    for label,a,b,g in GATES:
        v=cr(c[a],c[b]); ok=v>=g
        if not ok: fails.append(f'{label} {v:.2f}<{g}')
    print(f"{t['name']:6} {'PASS' if not fails else 'FAIL'}  " +
          ' | '.join(f"{label.split()[0]}={cr(c[a],c[b]):.1f}" for label,a,b,g in GATES))
    if fails:
        allok=False; print('   !!! '+ '; '.join(fails))
print('\n全部达标' if allok else '\n有不达标项，需调整')

# 导出规范数据
json.dump(dict(themes=THEMES,gates=[dict(label=l,a=a,b=b,g=g) for l,a,b,g in GATES]),
          open('tokens-direction1.json','w',encoding='utf-8'),ensure_ascii=False,indent=2)
print('wrote tokens-direction1.json')
