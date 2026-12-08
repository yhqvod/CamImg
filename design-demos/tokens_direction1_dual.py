# -*- coding: utf-8 -*-
"""方案一 · 8 台仪器 × 白天/夜晚双明度：16 组精确 token + 严格对比度验证。
生成 Dart 常量片段供 app_theme.dart 使用。"""
import json

def lin(c):
    c = c / 255
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

def lum(h):
    h = h.lstrip('#')
    r, g, b = [int(h[i:i+2], 16) for i in (0, 2, 4)]
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)

def cr(a, b):
    l1, l2 = lum(a), lum(b)
    hi, lo = max(l1, l2), min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)

# 每套：原生明度 + 另一明度的完整色彩 token
# 形态 token 不随明度改变（半径/网格/字体/硬边/纸张感都是仪器身份）
SETS = [
 dict(id='quietDarkroom', name='静默暗室', native='dark',
  dark=dict(bg='#0B0C0E',surface='#191B1E',bar='#101112',chip='#222428',line='#2A2C30',border='#3A3D42',
            text='#F5F4F0',subtext='#8B8F94',faint='#73777C',accent='#E8A34A',accentBlock='#E8A34A',
            onAccent='#101010',highlight='#E8A34A',photoBg='#151618',star='#FFC53D',danger='#FF6B6B',success='#5BD18A'),
  light=dict(bg='#F2F1ED',surface='#FFFFFF',bar='#E6E5E0',chip='#ECEBE6',line='#CFCEC7',border='#A8A69E',
            text='#141414',subtext='#565851',faint='#6E7069',accent='#8A5A12',accentBlock='#E8A34A',
            onAccent='#FFFFFF',highlight='#C7842A',photoBg='#E8E7E2',star='#B87F10',danger='#A82424',success='#1F6B42')),
 dict(id='liquidGlass', name='液态玻璃', native='dark',
  dark=dict(bg='#15142B',surface='#232047',bar='#1A1836',chip='#2E2A55',line='#3B356B',border='#4A4382',
            text='#F6F4FF',subtext='#C9C4E8',faint='#9C96C8',accent='#A48FFF',accentBlock='#7C6BFF',
            onAccent='#15142B',highlight='#A48FFF',photoBg='#1C1A3B',star='#FFC53D',danger='#FF8A7A',success='#69E6D0'),
  light=dict(bg='#F1EFFB',surface='#FFFFFF',bar='#E6E2F6',chip='#E9E5F8',line='#D3CDF0',border='#AFA6DE',
            text='#191633',subtext='#55507A',faint='#6D6890',accent='#5B45C4',accentBlock='#7C6BFF',
            onAccent='#FFFFFF',highlight='#6E5AE0',photoBg='#E8E4F6',star='#8A6200',danger='#A32E2E',success='#17725C')),
 dict(id='swissEditorial', name='编辑部网格', native='light',
  light=dict(bg='#F3F1EA',surface='#FFFFFF',bar='#111111',chip='#E5E3DB',line='#C9C7BF',border='#111111',
            text='#111111',subtext='#605E58',faint='#62605A',accent='#111111',accentBlock='#D8FF3E',
            onAccent='#F3F1EA',highlight='#D8FF3E',photoBg='#E5E3DB',star='#111111',danger='#D0342C',success='#2F7D4F'),
  dark=dict(bg='#111111',surface='#1A1A1A',bar='#000000',chip='#232323',line='#353535',border='#6A6A62',
            text='#F7F6F1',subtext='#B8B6AE',faint='#929088',accent='#F7F6F1',accentBlock='#D8FF3E',
            onAccent='#111111',highlight='#D8FF3E',photoBg='#151515',star='#F7F6F1',danger='#FF6B5E',success='#66C48A')),
 dict(id='neonUtility', name='霓虹工作台', native='dark',
  dark=dict(bg='#0E110F',surface='#1A201B',bar='#141814',chip='#232A24',line='#2A312B',border='#3A433B',
            text='#E9EFE7',subtext='#9BA79A',faint='#89968A',accent='#B8FF2E',accentBlock='#B8FF2E',
            onAccent='#0E110F',highlight='#B8FF2E',photoBg='#171C18',star='#FFD66B',danger='#FF7A45',success='#5BD18A'),
  light=dict(bg='#F1F5EE',surface='#FFFFFF',bar='#E4EBE1',chip='#E8EFE5',line='#CCD8C8',border='#9CAD98',
            text='#121A10',subtext='#4C5A48',faint='#647260',accent='#3F6B00',accentBlock='#B8FF2E',
            onAccent='#FFFFFF',highlight='#5B8F0A',photoBg='#E5EDE2',star='#856000',danger='#A32E1A',success='#1D6B42')),
 dict(id='neoAnalog', name='暖调胶片', native='light',
  light=dict(bg='#F3EADB',surface='#FBF6EC',bar='#E8DCC8',chip='#EDE1CD',line='#D9CAB4',border='#C9B79E',
            text='#2B211B',subtext='#72604C',faint='#72604C',accent='#B4461F',accentBlock='#E2673C',
            onAccent='#FFFFFF',highlight='#B8431A',photoBg='#E8DCC8',star='#B4461F',danger='#A8332B',success='#3F6E3D'),
  dark=dict(bg='#1E1712',surface='#2B211B',bar='#150F0C',chip='#352A21',line='#4A3B2E',border='#6B5542',
            text='#FBF3E5',subtext='#CDBBA1',faint='#AC9A81',accent='#F09A6B',accentBlock='#E2673C',
            onAccent='#1E1712',highlight='#E8753F',photoBg='#241C16',star='#F0B860',danger='#FF7A65',success='#7DBB74')),
 dict(id='softLight', name='柔光极简', native='light',
  light=dict(bg='#FAFAF8',surface='#FFFFFF',bar='#FFFFFF',chip='#EDF1F6',line='#E4E9F0',border='#D7DEE9',
            text='#1B1F26',subtext='#5C6B80',faint='#5C6B80',accent='#2E4FB8',accentBlock='#3B5BDB',
            onAccent='#FFFFFF',highlight='#3B5BDB',photoBg='#EDF1F6',star='#9A6E00',danger='#C43535',success='#237A51'),
  dark=dict(bg='#14171C',surface='#1C2026',bar='#0F1216',chip='#242930',line='#343B45',border='#4A5462',
            text='#F2F5F9',subtext='#B9C4D4',faint='#98A5B8',accent='#8FA9E8',accentBlock='#3B5BDB',
            onAccent='#10141A',highlight='#7C9BE8',photoBg='#181C22',star='#D6B050',danger='#FF7A7A',success='#63C295')),
 dict(id='cinematic', name='影院沉浸', native='dark',
  dark=dict(bg='#08090A',surface='#17181A',bar='#0C0D0E',chip='#1D1F20',line='#2A2C2E',border='#3A3C3E',
            text='#F5F1E9',subtext='#A6A5A0',faint='#8A8984',accent='#FF5545',accentBlock='#FF4D3D',
            onAccent='#08090A',highlight='#FF4D3D',photoBg='#101112',star='#FFD66B',danger='#FF6B6B',success='#5BD18A'),
  light=dict(bg='#F5F2EC',surface='#FFFFFF',bar='#E9E6DF',chip='#EDEAE3',line='#D6D2C8',border='#AAA69C',
            text='#171513',subtext='#57534C',faint='#6F6B63',accent='#AB2518',accentBlock='#FF4D3D',
            onAccent='#FFFFFF',highlight='#C43222',photoBg='#EAE7E0',star='#8A5F00',danger='#A32118',success='#1F6B42')),
 dict(id='blueprint', name='蓝图线框', native='dark',
  dark=dict(bg='#0B1E33',surface='#102942',bar='#0D2439',chip='#14304A',line='#1E4A63',border='#2C6280',
            text='#E8F3F7',subtext='#9FD8E8',faint='#8ABFD2',accent='#35D0E0',accentBlock='#35D0E0',
            onAccent='#0B1E33',highlight='#35D0E0',photoBg='#0E2540',star='#FFD66B',danger='#FF9A6C',success='#5BD18A'),
  light=dict(bg='#EAF3F8',surface='#FFFFFF',bar='#DCEAF2',chip='#E0EFF6',line='#C1DAE7',border='#8FB8CC',
            text='#0C2637',subtext='#3F6478',faint='#5C7D90',accent='#0B6E80',accentBlock='#35D0E0',
            onAccent='#FFFFFF',highlight='#138EA3',photoBg='#E2EFF6',star='#8A6200',danger='#B03327',success='#1C6E4C')),
]

# 与 app 测试完全同口径的门槛
def check(t, mode):
    fails = []
    def gate(label, a, b, g):
        v = cr(t[a], t[b])
        if v < g:
            fails.append(f'{label} {v:.2f}<{g}')
    gate('text/bg', 'text', 'bg', 7.0)
    gate('text/surface', 'text', 'surface', 7.0)
    for name in ('surface', 'chip', 'bg'):
        gate(f'subtext/{name}', 'subtext', name, 4.5)
        gate(f'faint/{name}', 'faint', name, 3.2)
    gate('accent/surface', 'accent', 'surface', 3.0)
    # onHighlight 由代码按实际对比挑黑/白，这里只要 highlight 不是死黑死白
    if lum(t['highlight']) <= 0.02 or lum(t['highlight']) >= 0.98:
        fails.append('highlight 太极端')
    # app_theme_test 的亮度差断言
    if abs(lum(t['accent']) - lum(t['bg'])) <= 0.18:
        fails.append('accent/bg 亮度差<0.18')
    if abs(lum(t['onAccent']) - lum(t['accent'])) <= 0.25:
        fails.append('onAccent/accent 亮度差<0.25')
    return fails

def dart_color(h):
    return 'Color(0xFF' + h.lstrip('#').upper() + ')'

def emit_dart():
    lines = []
    for s in SETS:
        for mode in ('dark', 'light'):
            if s['native'] == mode:
                continue
            c = s[mode]
            lines.append(f"    // {s['name']} · {'深色' if mode == 'dark' else '浅色'}变体")
            lines.append(f"    _mirror(id: AppThemeId.{s['id']}, brightness: Brightness.{mode},")
            keys = ['bg','surface','bar','chip','line','border','text','subtext','faint','accent','accentBlock',
                    'onAccent','highlight','photoBg','star','danger','success']
            body = ', '.join(f"{k}: {dart_color(c[k])}" for k in keys)
            lines.append(f"      {body}),")
    return '\n'.join(lines)

if __name__ == '__main__':
    print('=== 方案一 · 16 组严格验证 ===')
    bad = 0
    for s in SETS:
        for mode in ('dark', 'light'):
            c = s[mode]
            fails = check(c, mode)
            tag = f"{s['name']}·{'深' if mode=='dark' else '浅'}"
            if fails:
                bad += 1
                print(f'FAIL {tag}: ' + '; '.join(fails))
            else:
                print(f'PASS {tag}  text/bg={cr(c["text"],c["bg"]):.1f} '
                      f'sub/chip={cr(c["subtext"],c["chip"]):.1f} '
                      f'faint/bg={cr(c["faint"],c["bg"]):.1f}')
    print('\n镜像 token（Dart）：')
    print(emit_dart())
    json.dump(SETS, open('tokens-direction1-dual.json','w',encoding='utf-8'), ensure_ascii=False, indent=2)
    print('\n全部达标' if bad == 0 else f'\n{bad} 组不达标')
