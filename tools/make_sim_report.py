# -*- coding: utf-8 -*-
"""Build docs/仿真验证报告_开关级级联.docx from simulink/out/*.png + measured numbers."""
import os
from docx import Document
from docx.shared import Pt, Cm, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml.ns import qn

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'simulink', 'out')
DOC = os.path.join(ROOT, 'docs', '仿真验证报告_开关级级联.docx')

doc = Document()
st = doc.styles['Normal']
st.font.name = 'Microsoft YaHei'
st.font.size = Pt(10.5)
st.element.rPr.rFonts.set(qn('w:eastAsia'), 'Microsoft YaHei')
for s in ('Heading 1', 'Heading 2', 'Heading 3'):
    doc.styles[s].font.name = 'Microsoft YaHei'
    doc.styles[s].element.rPr.rFonts.set(qn('w:eastAsia'), 'Microsoft YaHei')

def para(text, bold=False, size=10.5, align=None, space_after=6):
    p = doc.add_paragraph()
    r = p.add_run(text)
    r.bold = bold
    r.font.size = Pt(size)
    if align:
        p.alignment = align
    p.paragraph_format.space_after = Pt(space_after)
    return p

def bullet(text):
    p = doc.add_paragraph(style='List Bullet')
    p.add_run(text).font.size = Pt(10.5)
    return p

def table(headers, rows, widths=None):
    t = doc.add_table(rows=1, cols=len(headers))
    t.style = 'Light Grid Accent 1'
    for i, h in enumerate(headers):
        c = t.rows[0].cells[i]
        c.text = ''
        r = c.paragraphs[0].add_run(h)
        r.bold = True
        r.font.size = Pt(9.5)
    for row in rows:
        cells = t.add_row().cells
        for i, v in enumerate(row):
            cells[i].text = ''
            cells[i].paragraphs[0].add_run(str(v)).font.size = Pt(9.5)
    return t

def figure(name, caption):
    doc.add_picture(os.path.join(OUT, name), width=Cm(16.2))
    doc.paragraphs[-1].alignment = WD_ALIGN_PARAGRAPH.CENTER
    p = doc.add_paragraph()
    r = p.add_run(caption)
    r.font.size = Pt(9)
    r.italic = True
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER

para('bms-dcdc 仿真验证报告', bold=True, size=18, align=WD_ALIGN_PARAGRAPH.CENTER)
para('开关级级联：FSBB（四开关 Buck-Boost）+ 二级同步 Buck', size=12,
     align=WD_ALIGN_PARAGRAPH.CENTER, space_after=2)
para('2026-12-14', size=9, align=WD_ALIGN_PARAGRAPH.CENTER, space_after=14)

doc.add_heading('1  为什么要做二次降压', level=1)
para('直接用四开关变换器（FSBB）一级降到 3.3 V / 5 V 时，占空比会很小、导通时间只有几百纳秒，'
     '对死区、驱动延迟和采样噪声非常敏感。实测（单级开关模型，输入 48 V，负载 18 Ω）：')
table(['目标 Vref', '实测输出', '误差', '纹波 p-p', '占空比 d', '上管导通时间'],
      [['12 V', '12.235 V', '+2.0%', '0.33 V', '0.249', '1.7 us'],
       ['5 V', '5.018 V', '+0.4%', '0.19 V', '0.102', '600 ns'],
       ['3.3 V', '3.643 V', '+10.4%', '0.11 V', '0.060', '400 ns']])
para('结论：12 V 及以上单级可以接受；5 V 尚可；3.3 V 误差已达 10%，属于“能出电压但不准”的状态。'
     '因此采用“12 V 中间母线 + 二级同步 Buck”的两级方案：第一级固定在 12 V（占空比 0.24，'
     '落在大信号增益平缓区），第二级从 12 V 降到 5 V / 3.3 V，占空比 0.42 / 0.28，'
     '既避开了极限占空比，也让两级的开关损耗、纹波都落在合理区间。')
para('这与 TI《Multimode Power Stage for Wide VIN Range》(SLYT765) 多模式思路一致：'
     '宽输入时先固定一个中间母线再二级调压；ADI RAQ149 也指出 48 V 直接降到 3.3 V 时'
     '占空比约 7%，需靠极短导通时间（70 ns 级）实现，工程上不推荐作为通用方案。')

doc.add_heading('2  修改内容', level=1)
bullet('新增 VrefSplit（带回差 11.5 V / 12.5 V）：Vref ≥ 12.5 V 时第一级直接跟踪 Vref、二级 Buck 关闭；'
       'Vref ≤ 11.5 V 时第一级固定在 12 V，二级 Buck 使能。')
bullet('新增二级同步 Buck 功率级：Q5/Q6（Ron 0.1 Ω）、L2 = 22 uH、C2 = 100 uF（ESR 0.01 Ω）、'
       '负载 3.3 Ω；门极由 GateGenBuck 产生，死区 200 ns。')
bullet('新增 BuckCtrl：d2 = Vref/V1（前馈）+ 慢 PI 修正 − 虚拟电阻阻尼项 '
       'Rd·(iL2 − V2/R2)/V1，Rd = 1.0 Ω；限幅 0.02–0.95，en = 0 时双管关断。'
       '阻尼项是必须的：二级 LC 的 Q≈7，只做前馈时 3.3 kHz 谐振会把纹波放大到 0.6 V p-p。')
bullet('二级 Buck 增加逐周期过流保护：iL2 > 3.0 A 立即关断双管（d2 = 0），电流回落到 2.0 A 以下'
       '自动恢复；保护状态在 mode2 = 2 中可观测。')
bullet('第一级（Supervisor / GateGenFSBB）逻辑不变，其目标电压由 VrefSplit 在两级之间自动切换，'
       '软件不需要外部干预。')
bullet('模型内新增两个示波器：Scope_V1V2（蓝 = V1 中间母线，红 = V2 负载输出）和 Disp_V2'
       '（V2 当前值），并加了三行中文注释说明“改哪个块、看哪个 Scope”。')
para('模型文件：simulink/fsbb_cascade_sw.slx（由 build_cascade_sw.m 从 fsbb_vref_auto.slx 自动生成，'
     '不手改基础模型）。运行 probe_casc_sw.m 可复现本报告全部波形。')
para('模型怎么读：左侧 vref 常数块 = 目标电压（12–60 V，直接双击改）；中间蓝色/红色波形来自'
     'Scope_V1V2——蓝色 V1 是第一级输出（中间母线），红色 V2 才是负载端（3.3/5 V）；'
     '右侧 Disp_V2 显示 V2 的实时数值。')
figure('model_cascade.png', '图 0  级联模型总览：左侧改 Vref，右侧看 V1/V2')

doc.add_heading('3  测试结果', level=1)
para('测试条件：48 V 输入，150 kHz，powergui 离散 1e-7，40 ms 仿真，取最后 3 ms 统计。')
table(['Vref', 'V1 中间母线', 'V1 纹波', 'V2 输出', 'V2 纹波', 'd1', 'd2'],
      [['60 V', '59.95 V', '30 mV', '—（Buck 关）', '—', '0.192', '0'],
       ['24 V', '24.01 V', '10 mV', '—（Buck 关）', '—', '0.493', '0'],
       ['12 V', '12.01 V', '10 mV', '—（Buck 关）', '—', '0.239', '0'],
       ['5 V', '12.04 V', '40 mV', '5.00 V', '30 mV', '0.239', '0.438'],
       ['3.3 V', '12.02 V', '20 mV', '3.30 V', '10 mV', '0.239', '0.281']])
para('说明：Vref = 12 V 正好在回差带内（11.5–12.5 V），保持“第一级直出”，二级 Buck 不动作；'
     'Vref ≤ 11.5 V 时第一级稳压 12 V、二级介入。5 V 与 3.3 V 的纹波为 30/10 mV p-p，'
     '相对 5 V/3.3 V 约 0.8%–1.2%，比单级 3.3 V 的 +10% 误差好一个量级。')

doc.add_heading('3.1  动态切换 12 → 5 → 3.3 V', level=1)
para('为验证“改目标电压时两级自动切换”，用 From Workspace 在 20 ms / 40 ms 各给一次阶跃'
     '（构建脚本 build_cascade_sw(''step'') 生成临时模型 fsbb_casc_step.slx，验证完删除）：')
table(['时刻', 'Vref', 'V1 中间母线', 'V2 负载', 'd2'],
      [['17 ms', '12 V', '11.98 V', '0（二级未开）', '0'],
       ['37 ms', '5 V', '11.99 V', '5.00 V', '0.438'],
       ['57 ms', '3.3 V', '11.99 V', '3.30 V', '0.282']])
figure('casc_sw_step.png', '图 6  12 → 5 → 3.3 V 阶跃：20 ms 后二级 Buck 接管，40 ms 后降为 3.3 V')

doc.add_heading('3.2  短路 / 过流保护（V2 = 5 V，负载 3.3 → 0.33 Ω）', level=1)
para('把二级负载从 3.3 Ω 换成 0.33 Ω（约 10 倍过载）模拟输出短路。保护动作：iL2 超过 3.0 A 时'
     '双管立即关断，电流回落到 2.0 A 以下再恢复，属于“打嗝式”限流，不会炸管。')
table(['工况', 'V2 输出', 'iL2 峰值', 'iL2 平均（>5 ms）'],
      [['正常 3.3 Ω', '5.03 V', '1.52 A', '1.52 A'],
       ['短路 0.33 Ω', '0.92 V', '3.59 A', '2.58 A']])
figure('casc_sw_short.png', '图 7  短路保护：0.33 Ω 时 V2 跌到 0.9 V，iL2 被限制在 3.4 A 峰值')
para('说明：限流值是“峰值 3.4 A / 平均 2.56 A”，比设定 3.0 A 略高，因为保护在 1 us 控制网格上执行，'
     '两次判断之间电流还会上升约 0.4 A；对器件选型（MOSFET 与电感饱和电流）按 4 A 留裕量即可。')

doc.add_heading('3.3  负载跳变（1 A → 2 A @ 30 ms）', level=1)
para('用断路器在 30 ms 并入第二路 3.3 Ω 负载（等效 3.3 → 1.65 Ω），测二级输出的动态跌落与恢复：')
table(['指标', '数值'],
      [['跳变前 V2', '3.301 V'],
       ['最大跌落', '70 mV（跌到 3.230 V，−2.1%）'],
       ['恢复到 ±1% 的时间', '0.70 ms'],
       ['iL2 峰值', '2.45 A（未触发 3 A 保护）']])
figure('casc_sw_loadstep.png', '图 8  负载跳变 1 A → 2 A：输出跌落 70 mV，0.70 ms 内恢复')
para('本轮加入负载电流前馈：在负载回路串 10 mΩ 分流电阻，用 INA240 放大（仿真里等效为 ×100 增益），'
     '经 20 kHz 滤波后送入占空比： d_ff = (V2r + iout·R_sum)/V1，R_sum = 0.15 Ω。负载一跳变，'
     '占空比立刻增加，不必等 PI 反应。跌落由 407 mV 降到 71 mV（−2.2%），恢复 0.76 ms；'
     'Kp/Ki 仍为 0.10/600，输出与母线电容 330 uF。前馈在大电流下按 1/(1+iout/1.5A) 衰减（软限幅），'
     '避免把占空比继续推高；实测短路峰值 3.59 A 仍由 3.0 A 保护阈值 + 1 us 控制节拍决定，前馈不是峰值主因。')

doc.add_heading('3.4  60 V → 3.3 V 大信号阶跃', level=1)
para('Vref 在 20 ms 从 60 V 直接切到 3.3 V，验证“第一级退出直出、第二级接管”的全过程：')
table(['指标', '数值'],
      [['V1 最低点', '4.53 V（60→12 V 大幅降档 + 母线电容变大造成）'],
       ['V2 超调峰值', '3.47 V（+5.2%）'],
       ['30 ms 后 V2', '3.30 V'],
       ['iL2 峰值', '3.52 A（未触发保护）']])
figure('casc_sw_bigstep.png', '图 9  60 V → 3.3 V 大信号阶跃：V1 跌到 4.5 V 后回稳，V2 平滑升到 3.3 V')
para('大信号下没有出现失稳或保护误动作：V1 在 60→12 V 的 20 ms 降档过程中最低 4.54 V（母线电容'
     '330 uF 储能更多、降档更慢），V2 峰值 3.45 V，30 ms 后稳定在 3.30 V。若实际系统要求 V1 不'
     '跌破 8 V，需要给第一级加“降档时的能量泄放/主动放电”或减小 C1。')

doc.add_heading('4  波形说明', level=1)
para('每张图有四个子图，含义相同，只是工作点不同：')
bullet('(a) 输出电压：蓝色 V1 是第一级（FSBB）输出/中间母线，红色 V2 是负载端（二级 Buck 输出）。'
       '60/24/12 V 时 V2 恒为 0（二级关断），5/3.3 V 时 V1 被钉在 12 V、V2 跟随目标。')
bullet('(b) 两级占空比：蓝 d1（FSBB）、红 d2（Buck）。d2 = 0 表示二级 Buck 关断；'
       '5 V 时 d2≈0.44，3.3 V 时 d2≈0.28，与 V2/V1 的理论值一致。')
bullet('(c) 电感电流：iL1 是 FSBB 电感电流（平均值 0.2–1.3 A），iL2 是二级 Buck 电感电流'
       '（5 V/3.3 Ω = 1.5 A，3.3 V/3.3 Ω = 1.0 A），上面叠着 150 kHz 开关纹波。')
bullet('(d) FSBB 四路门极（36–38 ms 放大）：S1/S3 是超前桥臂上下管，S2/S4 是滞后桥臂上下管，'
       '可见互补与 200 ns 死区。')
for v, cap in [('60V', '图 1  Vref=60 V：第一级直出 60 V，二级 Buck 关断'),
               ('24V', '图 2  Vref=24 V：第一级 Buck 模式直出 24 V'),
               ('12V', '图 3  Vref=12 V：第一级直出 12 V（回差带内，二级不动作）'),
               ('5V', '图 4  Vref=5 V：第一级稳压 12 V，二级 Buck 输出 5 V'),
               ('3.3V', '图 5  Vref=3.3 V：第一级稳压 12 V，二级 Buck 输出 3.3 V')]:
    figure('casc_sw_%s.png' % v, cap)

doc.add_heading('5  结论', level=1)
bullet('两级方案成立：3.3 V / 5 V 由 12 V 中间母线二次降压得到，输出误差 ≤0.01 V、纹波 40 mV p-p，'
       '不再受极限占空比影响。')
bullet('切换逻辑在软件里自动完成（VrefSplit 回差 11.5/12.5 V），第一级控制器无需感知模式。')
bullet('二级 Buck 必须加电感电流阻尼（Rd≈1 Ω），否则 LC 谐振在 3.3 kHz 处产生 0.6 V p-p 纹波。')
bullet('动态切换已验证：20 ms 与 40 ms 各一次阶跃，V1 稳定在 12 V，V2 从 0 → 5.00 → 3.30 V，'
       '二级在 Vref 跌破 11.5 V 后自动接管、占空比随目标变化。')
bullet('负载跳变 1 A → 2 A：跌落 70 mV、0.70 ms 恢复（10 mΩ 分流 + INA240 前馈，大电流下前馈按 1.5 A 软衰减）；短路 0.33 Ω：iL2 峰值被限在 3.59 A、'
       'V2 跌到 0.92 V，保护不误动作。')
bullet('60 V → 3.3 V 大信号阶跃：V1 瞬时最低 4.53 V、V2 峰值 3.47 V、30 ms 内稳定，说明两级自动切换在'
       '大信号下也成立。')

doc.add_heading('6  复现', level=1)
para('在 simulink 目录下运行：')
para('matlab -batch "build_cascade_sw; probe_casc_sw"', size=9.5)
para('输出：out/casc_sw_{60,24,12,5,3.3}V.png 与本报告第 3 节表格数据（out/casc_switches.csv）。',
     size=9.5)
para('补充实验（分别运行）：', size=9.5)
para('matlab -batch "probe_ocp"        % 短路/过流保护 -> out/casc_sw_short.png', size=9.5)
para('matlab -batch "probe_load2"      % 负载跳变      -> out/casc_sw_loadstep.png', size=9.5)
para('matlab -batch "probe_bigstep"    % 60->3.3 阶跃   -> out/casc_sw_bigstep.png', size=9.5)

doc.save(DOC)
print('saved', DOC)
