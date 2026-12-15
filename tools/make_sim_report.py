# -*- coding: utf-8 -*-
"""Build docs/仿真验证报告_开关级联.docx from simulink/out/*.png + measured numbers."""
import os
from docx import Document
from docx.shared import Pt, Cm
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


def table(headers, rows):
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
para('2026-12-15（Kdamp=0.05，VrefSplit 5.5/6.5 V）', size=9,
     align=WD_ALIGN_PARAGRAPH.CENTER, space_after=14)

doc.add_heading('1  为什么要做二次降压', level=1)
para('直接用四开关变换器（FSBB）一级降到 3.3 V / 5 V 时，占空比会很小、导通时间只有几百纳秒，'
     '对死区、驱动延迟和采样噪声非常敏感。单级开关模型（输入 48 V，负载 18 Ω）实测：')
table(['目标 Vref', '实测输出', '误差', '纹波 p-p', '占空比 d', '上管导通时间'],
      [['12 V', '12.235 V', '+2.0%', '0.33 V', '0.249', '1.7 us'],
       ['5 V', '5.018 V', '+0.4%', '0.19 V', '0.102', '600 ns'],
       ['3.3 V', '3.643 V', '+10.4%', '0.11 V', '0.060', '400 ns']])
para('结论：12 V 及以上单级可以接受；5 V 尚可；3.3 V 误差已达 10%，属于“能出电压但不准”的状态。'
     '因此采用“12 V 中间母线 + 二级同步 Buck”的两级方案处理 3.3/5 V：第一级固定在 12 V'
     '（占空比 0.24，落在大信号增益平缓区），第二级从 12 V 降到 5 V / 3.3 V，占空比 0.44 / 0.28。')
para('但两级并不是“越低越要二级”：9–11 V 若走 12 V 母线，二级 Buck 占空比要到 0.75–0.92，'
     '有效导通时间过短、失去调节和限流余量，反而更差。所以 6–60 V 全部由 FSBB 直出，'
     '只有 5.5 V 以下才切到二级；切换滞环放在 5.5/6.5 V。')
para('这与 TI《Multimode Power Stage for Wide VIN Range》(SLYT765) 的多模式思路一致：'
     '按总降压比和最小导通时间选拓扑；ADI RAQ149 也指出 48 V 直接降到 3.3 V 时占空比约 7%，'
     '需靠 70 ns 级导通时间，工程上不推荐作为通用方案。')

doc.add_heading('2  修改内容', level=1)
bullet('VrefSplit（滞环 5.5 V / 6.5 V）：Vref > 6.5 V 时第一级直出、二级 Buck 关闭、旁路闭合；'
       'Vref < 5.5 V 时第一级稳压 12 V、二级 Buck 使能、旁路打开；5.5–6.5 V 保持原状态防抖。')
bullet('新增 BypassGate + Bypass 断路器：直出时把负载直接接到 V1；Vref > 12.5 V 或走二级时打开，'
       '避免 24/60 V 加到 3.3 Ω 台架负载上；从高直出或级联切到低直出时，等 V1 降到 Vref+0.5 V 再闭合；'
       '直出→直出调压期间保持闭合，防止负载突卸造成母线过冲。')
bullet('第一级阻尼 Kdamp 由 0.10 降到 0.05 /A（等效虚拟电阻 Kdamp·Vin≈2.4 Ω）。'
       '原来 0.10 时 10 V 直出只剩约 0.1 的占空比余量，输出会在 8 V 附近低频摆动；'
       '降到 0.05 后 6–11 V 直出纹波为 4–8 mV。')
bullet('二级同步 Buck：Q5/Q6（Ron 0.1 Ω）、L2 = 22 uH、C2 = 100 uF（ESR 0.01 Ω）、'
       '负载 3.3 Ω；门极由 GateGenBuck 产生，死区 200 ns。')
bullet('BuckCtrl：d2 = (V2r + iout·Rsum)/V1（前馈）+ 慢 PI 修正 − Rd·(iL2 − iout)/V1，'
       'Rd = 1.0 Ω；限幅 0.02–0.95，en = 0 时双管关断。阻尼项用于抑制二级 LC 3.3 kHz 谐振。')
bullet('二级 Buck 逐周期过流保护：iL2 > 3.0 A 立即关断双管，回落到 2.0 A 以下自动恢复；'
       '保护状态在 mode2 = 2 可观测。')
bullet('负载电流前馈：负载回路串 10 mΩ Rshunt（仿真等效 ×100 放大，硬件为 INA240 50 倍），'
       '经 20 kHz 滤波后送入占空比；前馈在大电流下按 1/(1+iout/1.5A) 软衰减。')
bullet("模型同步方式：fcn/*.m 用 sync_model_code 写回现有模型的 MATLAB Function 块，"
       "不改手工排版；build_cascade_sw 默认拒绝覆盖 fsbb_cascade_sw.slx，"
       "实验变体用 build_cascade_sw('step')/('load') 生成。")

doc.add_heading('3  测试结果', level=1)
para('测试条件：48 V 输入，150 kHz，powergui 离散 1e-7，稳态 40 ms，取最后 3 ms 统计。')

doc.add_heading('3.1  稳态（60/24/12/5/3.3 V）', level=2)
table(['Vref', 'V1 中间母线', 'V1 纹波', 'V2 输出', 'V2 纹波', 'd1', 'd2'],
      [['60 V', '60.01 V', '57 mV', '—（直出，旁路开）', '—', '0.192', '0'],
       ['24 V', '24.00 V', '13 mV', '—（直出，旁路开）', '—', '0.493', '0'],
       ['12 V', '12.00 V', '8 mV', '12.00 V', '7 mV', '0.239', '0'],
       ['5 V', '11.99 V', '63 mV', '5.00 V', '31 mV', '0.239', '0.438'],
       ['3.3 V', '11.99 V', '40 mV', '3.30 V', '19 mV', '0.239', '0.282']])
para('说明：Vref = 12 V 为直出，Bypass 闭合，负载直接接 V1；Vref < 5.5 V 时第一级稳压 12 V、'
     '二级 Buck 接管，5 V 与 3.3 V 的 V2 纹波为 31/19 mV p-p。60/24 V 直出时旁路打开，'
     '3.3 Ω 台架负载不接入。')

doc.add_heading('3.2  6–11 V 直出（原问题工况）', level=2)
para('Kdamp=0.05 后，目标落在 6–11 V 时全部由第一级直出，不再经过 12 V 中间母线：')
table(['Vref', 'V1 实测', 'V1 纹波 p-p', '输出误差'],
      [['11 V', '11.00 V', '6 mV', '0.00 V'],
       ['10 V', '10.00 V', '8 mV', '0.00 V'],
       ['9 V', '9.00 V', '7 mV', '0.00 V'],
       ['8 V', '8.00 V', '8 mV', '0.00 V'],
       ['6 V', '6.00 V', '4 mV', '0.00 V']])
para('对比：Kdamp=0.10 时 10 V 直出纹波 81 mV、输出跌到 8 V 附近并低频摆动；'
     '曾尝试仅对阻尼项做 AC 高通（100 Hz）以消除直流压降，结果 11 V 218 mV、9 V 197 mV、'
     '6 V 252 mV、8 V 126 mV 更差，已回退。')

doc.add_heading('3.3  动态切换 12 → 9 → 6 → 5 → 3.3 → 10 V', level=2)
para("Vref 每 50 ms 阶跃一次（build_cascade_sw('step') 生成实验模型 fsbb_casc_step.slx），"
     "验证直出/级联自动切换与旁路状态机：")
table(['段', 'Vref', 'V1 稳态', 'V2 稳态', 'V1 纹波', 'V2 纹波', 'd2'],
      [['1', '12 V', '12.00 V', '11.99 V', '14 mV', '14 mV', '0'],
       ['2', '9 V', '9.00 V', '9.00 V', '4 mV', '4 mV', '0'],
       ['3', '6 V', '6.00 V', '6.00 V', '4 mV', '4 mV', '0'],
       ['4', '5 V', '11.99 V', '5.00 V', '59 mV', '40 mV', '0.438'],
       ['5', '3.3 V', '12.00 V', '3.30 V', '32 mV', '25 mV', '0.282'],
       ['6', '10 V', '10.00 V', '10.00 V', '3 mV', '3 mV', '0']])
figure('casc_sw_vstep.png', '图 1  Vref 12→9→6→5→3.3→10 V：6 V 以上直出，5/3.3 V 切到 12 V 中间母线，10 V 切回直出')
para('切换过程无明显过冲：从 3.3 V 回到 10 V 时 V2 峰值 10.01 V，没有暴露 12 V 中间母线；'
     '从 6 V 降到 5 V 时峰值 6.56 V（切换前电平），随后回稳到 5.00 V；所有稳态误差 < 0.05%。')

doc.add_heading('3.4  短路 / 过流保护（V2 = 5 V，负载 3.3 → 0.33 Ω）', level=2)
para('把二级负载从 3.3 Ω 换成 0.33 Ω（约 10 倍过载）模拟输出短路。保护动作：iL2 超过 3.0 A 时'
     '双管立即关断，电流回落到 2.0 A 以下再恢复，属于“打嗝式”限流，不会炸管。')
table(['工况', 'V2 输出', 'iL2 峰值', 'iL2 平均（>5 ms）'],
      [['正常 3.3 Ω', '5.02 V', '1.52 A', '1.52 A'],
       ['短路 0.33 Ω', '0.91 V', '3.56 A', '2.58 A']])
figure('casc_sw_short.png', '图 2  短路保护：0.33 Ω 时 V2 跌到 0.91 V，iL2 被限制在 3.56 A 峰值')
para('说明：限流值是“峰值 3.56 A / 平均 2.58 A”，比设定 3.0 A 略高，因为保护在 1 us 控制网格上执行，'
     '两次判断之间电流还会上升约 0.4 A；器件（MOSFET 与电感饱和电流）按 4 A 以上留裕量。')

doc.add_heading('3.5  负载跳变（1 A → 2 A @ 30 ms）', level=2)
para('用断路器在 30 ms 并入第二路 3.3 Ω 负载（等效 3.3 → 1.65 Ω），测二级输出的动态跌落与恢复：')
table(['指标', '数值'],
      [['跳变前 V2', '3.300 V'],
       ['最大跌落', '83 mV（跌到 3.217 V，−2.5%）'],
       ['恢复到 ±1% 的时间', '0.68 ms'],
       ['V1 最低点（跳变瞬间）', '11.247 V（sag 753 mV）'],
       ['iL2 峰值', '3.02 A（全段最大值，贴近 3.0 A 保护阈值）']])
figure('casc_sw_loadstep.png', '图 3  负载跳变 1 A → 2 A：输出跌落 83 mV，0.68 ms 内恢复')
para('负载电流前馈：在负载回路串 10 mΩ 分流电阻，用 INA240 放大（仿真里等效为 ×100 增益），'
     '经 20 kHz 滤波后送入占空比：d_ff = (V2r + iout·R_sum)/V1，R_sum = 0.15 Ω。负载一跳变，'
     '占空比立刻增加，不必等 PI 反应。前馈在大电流下按 1/(1+iout/1.5A) 衰减（软限幅），'
     '避免短路/大信号时把占空比继续推高。注意 iL2 瞬态峰值已到 3.02 A，'
     '若负载还要增大，应同步提高 OCP 阈值并核对电感饱和电流，而不是只调 PI。')

doc.add_heading('3.6  60 V → 3.3 V 大信号阶跃', level=2)
para('Vref 在 20 ms 从 60 V 直接切到 3.3 V，验证“第一级退出直出、第二级接管”的全过程：')
table(['指标', '数值'],
      [['V1 最低点', '6.56 V（60→12 V 降档 + 母线电容较大）'],
       ['V2 超调峰值', '3.47 V（+5.2%）'],
       ['30 ms 后 V2', '3.30 V'],
       ['iL2 峰值', '3.55 A（保护动作后恢复）']])
figure('casc_sw_bigstep.png', '图 4  60 V → 3.3 V 大信号阶跃：V1 最低 6.56 V 后回稳，V2 平滑升到 3.3 V')
para('Kdamp=0.05 下 V1 最低点由 0.10 时的 4.53 V 抬升到 6.56 V，V2 峰值 3.47 V，30 ms 后稳定在 3.30 V。'
     '若实际系统要求 V1 不跌破 8 V，需要第一级加降档时的主动放电/能量泄放或减小 C1。')

doc.add_heading('4  波形说明', level=1)
para('每张图有四个子图，含义相同，只是工作点不同：')
bullet('(a) 输出电压：蓝色 V1 是第一级（FSBB）输出/中间母线，红色 V2 是负载端（二级 Buck 输出）。'
       '6 V 以上直出时 V1=V2（旁路闭合）；5/3.3 V 时 V1 被钉在 12 V、V2 跟随目标。')
bullet('(b) 两级占空比：蓝 d1（FSBB）、红 d2（Buck）。d2 = 0 表示二级 Buck 关断；'
       '5 V 时 d2≈0.44，3.3 V 时 d2≈0.28，与 V2/V1 理论值一致。')
bullet('(c) 电感电流：iL1 是 FSBB 电感电流，iL2 是二级 Buck 电感电流'
       '（5 V/3.3 Ω = 1.5 A，3.3 V/3.3 Ω = 1.0 A），上面叠着 150 kHz 开关纹波。')
bullet('(d) FSBB 四路门极（36–38 ms 放大）：S1/S3 是超前桥臂上下管，S2/S4 是滞后桥臂上下管，'
       '可见互补与 200 ns 死区。')
for v, cap in [('60V', '图 5  Vref=60 V：第一级直出 60 V，旁路打开'),
               ('24V', '图 6  Vref=24 V：第一级 Buck 模式直出 24 V，旁路打开'),
               ('12V', '图 7  Vref=12 V：第一级直出 12 V，旁路闭合'),
               ('5V', '图 8  Vref=5 V：第一级稳压 12 V，二级 Buck 输出 5 V'),
               ('3.3V', '图 9  Vref=3.3 V：第一级稳压 12 V，二级 Buck 输出 3.3 V')]:
    figure('casc_sw_%s.png' % v, cap)

doc.add_heading('5  结论', level=1)
bullet('两级方案成立：3.3 V / 5 V 由 12 V 中间母线二次降压得到，输出误差 ≤0.01 V、'
       '纹波 19–31 mV p-p，不再受极限占空比影响。')
bullet('6–11 V 改为第一级直出：Kdamp=0.05 后 9/10 V 纹波 7/8 mV，输出误差 0；'
       '不再出现“设 10 V 只出 8 V”的低频摆动。')
bullet('切换逻辑全部在软件里自动完成（VrefSplit 滞环 5.5/6.5 V + BypassGate 状态机），'
       '第一级控制器无需外部干预；直出→直出调压不会卸掉负载。')
bullet('虚拟电阻有两处：第一级 Kdamp=0.05 /A（等效 2.4 Ω）与二级 Rd=1.0 Ω；'
       'Rshunt=10 mΩ 只用于测负载电流做前馈；C2 的 0.01 Ω 是 ESR，不是消纹波元件。')
bullet('动态验证通过：Vref 12→9→6→5→3.3→10 V 自动切换，3.3→10 V 无 12 V 过冲；'
       '负载跳变 1→2 A 跌落 83 mV、0.68 ms 恢复；短路 0.33 Ω iL2 峰值 3.56 A；'
       '60→3.3 V 大信号 V1 最低 6.56 V、V2 峰值 3.47 V。')

doc.add_heading('6  复现', level=1)
para('在 simulink 目录下运行：')
para('matlab -batch "sync_model_code; probe_casc_sw"', size=9.5)
para('输出：out/casc_sw_{60,24,12,5,3.3}V.png 与 out/casc_switches.csv。', size=9.5)
para('补充实验（分别运行）：', size=9.5)
para('matlab -batch "probe_vhigh"      % 6–11 V 直出纹波', size=9.5)
para('matlab -batch "probe_casc_vstep"  % 12→9→6→5→3.3→10 V 自动切换 -> out/casc_sw_vstep.png', size=9.5)
para('matlab -batch "probe_ocp"        % 短路/过流保护 -> out/casc_sw_short.png', size=9.5)
para('matlab -batch "probe_load2"      % 负载跳变     -> out/casc_sw_loadstep.png', size=9.5)
para('matlab -batch "probe_bigstep"    % 60->3.3 阶跃  -> out/casc_sw_bigstep.png', size=9.5)

doc.save(DOC)
print('saved', DOC)
