#!/usr/bin/env python3
"""生成这个文件夹里的五张 SVG。

跑法：python3 make.py
需要 Pillow 和 Noto Sans CJK（只用来量字宽）。放不下的字、压在一起的字都会让脚本停下。
"""
import importlib.util
import pathlib
from html import escape

from PIL import ImageFont

HERE = pathlib.Path(__file__).parent
FONTS = {False: "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
         True: "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"}
FAMILY = "PingFang SC, Noto Sans CJK SC, Microsoft YaHei, sans-serif"
NAVY, AMBER, DEEP, PAPER, INK = "#0E1729", "#F5B335", "#A16207", "#F7F5F2", "#0C0A09"
RED, GREEN, GREY, LINE, SOFT = "#C0392B", "#1E7A46", "#565D69", "#D9D4CC", "#EDE9E3"
PALE = {RED: "#FBEAE7", GREEN: "#E6F3EB", DEEP: "#FBF1DC", GREY: "#EDE9E3"}
LEVEL = {"高": RED, "中": DEEP, "低": GREY}
_cache = {}


def width(text, size, bold=False):
    key = (size, bold)
    if key not in _cache:
        _cache[key] = ImageFont.truetype(FONTS[bold], size * 10, index=2)
    return _cache[key].getlength(text) / 10


class Sheet:
    def __init__(self, w, h, title, sub):
        self.w, self.h, self.out, self.texts, self.title = w, h, [], [], title
        self.rect(0, 0, w, h, PAPER)
        self.rect(0, 0, w, 92, NAVY)
        self.rect(0, 92, w, 4, AMBER)
        self.text(40, 42, title, 26, "#FFFFFF", bold=True, room=w - 80)
        self.text(40, 72, sub, 15, "#C9CEDA", room=w - 80)

    def rect(self, x, y, w, h, fill, stroke=None, r=0, dash=None):
        extra = f' stroke="{stroke}" stroke-width="1.5"' if stroke else ""
        extra += f' stroke-dasharray="{dash}"' if dash else ""
        self.out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"{extra}/>')

    def line(self, pts, colour=GREY, w=2, arrow=False, dash=None):
        d = " ".join(f"{x},{y}" for x, y in pts)
        extra = ' marker-end="url(#a)"' if arrow else ""
        extra += f' stroke-dasharray="{dash}"' if dash else ""
        self.out.append(f'<polyline points="{d}" fill="none" stroke="{colour}" stroke-width="{w}"{extra}/>')

    def circle(self, x, y, r, fill, stroke=None):
        extra = f' stroke="{stroke}" stroke-width="2"' if stroke else ""
        self.out.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}"{extra}/>')

    def text(self, x, y, s, size=15, fill=INK, bold=False, anchor="start", room=None):
        w = width(s, size, bold)
        if room is not None and w > room:
            raise SystemExit(f"{self.title}：放不下「{s}」{w:.0f} > {room:.0f}")
        left = {"start": x, "middle": x - w / 2, "end": x - w}[anchor]
        box = (left, y - size * 0.86, left + w, y + size * 0.16)
        if box[0] < 0 or box[2] > self.w or box[3] > self.h:
            raise SystemExit(f"{self.title}：出了画布「{s}」")
        for other, name in self.texts:
            if box[0] < other[2] and other[0] < box[2] and box[1] < other[3] and other[1] < box[3]:
                raise SystemExit(f"{self.title}：「{s}」压住「{name}」")
        self.texts.append((box, s))
        weight = ' font-weight="700"' if bold else ""
        self.out.append(f'<text x="{x}" y="{y}" font-size="{size}" fill="{fill}" text-anchor="{anchor}"{weight}>{escape(s)}</text>')

    def para(self, x, y, s, room, size=15, fill=INK, bold=False, lead=1.45, most=9):
        lines, now = [], ""
        for ch in s:
            if width(now + ch, size, bold) > room and ch not in "，。、；：」）？！":
                lines.append(now)
                now = ch.lstrip()
            else:
                now += ch
        lines.append(now)
        if len(lines) > most:
            raise SystemExit(f"{self.title}：行数太多「{s}」{len(lines)}")
        for n, l in enumerate(lines):
            self.text(x, y + n * size * lead, l, size, fill, bold)
        return y + len(lines) * size * lead

    def badge(self, x, y, code, level):
        self.rect(x, y, 38, 24, LEVEL[level], r=12)
        self.text(x + 19, y + 17, code, 14, "#FFFFFF", True, "middle", room=34)

    def save(self, name, desc):
        head = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" width="{self.w}" '
                f'height="{self.h}" font-family="{FAMILY}" role="img" aria-labelledby="t d">'
                f'<title id="t">{escape(self.title)}</title><desc id="d">{escape(desc)}</desc>'
                f'<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
                f'orient="auto"><path d="M0,0 L10,5 L0,10 z" fill="{GREY}"/></marker></defs>')
        (HERE / name).write_text(head + "\n".join(self.out) + "</svg>\n", encoding="utf-8")


def legend(s, y):
    x = 40
    for level, words in (("高", "核心承诺落空"), ("中", "绊倒一部分人"), ("低", "顺手修")):
        s.rect(x, y - 14, 30, 18, LEVEL[level], r=9)
        s.text(x + 38, y, f"{level}：{words}", 15, INK)
        x += 60 + width(f"{level}：{words}", 15)
    return x


def architecture():
    s = Sheet(1320, 900, "1 结构和弱点", "从左到右是数据走的路。圆角标记是审计里的编号，颜色是级别。")
    cw, gap, x0, bh = 218, 38, 40, 104
    xs = [x0 + n * (cw + gap) for n in range(5)]
    for x, head in zip(xs, ("来源", "读取", "记住和判断", "得出结论", "你看到的")):
        s.text(x, 130, head, 17, DEEP, True)

    def node(col, y, name, note, badges=(), h=bh):
        x = xs[col]
        s.rect(x, y, cw, h, "#FFFFFF", LINE, 10)
        s.text(x + 14, y + 28, name, 17, INK, True, room=cw - 28)
        end = s.para(x + 14, y + 50, note, cw - 28, 14, GREY, most=2)
        if badges:
            assert end <= y + h - 24, name
        for n, (code, level) in enumerate(badges):
            s.badge(x + 14 + n * 44, y + h - 32, code, level)

    rows = [150, 300, 450, 600]
    node(0, rows[0], "Claude 的登录", "只读，不改。用它去问额度", h=bh)
    node(1, rows[0], "Claude 读取", "额度、套餐", (("A5", "中"), ("C3", "中")))
    node(2, rows[0], "测速记录", "每个额度窗口一份", (("A4", "高"),))
    node(3, rows[0], "预测", "撑不撑得到重置", (("C1", "中"),))
    node(4, rows[0], "菜单栏和面板", "第一眼看到的数字", (("B3", "中"), ("B6", "中")), h=254)
    node(0, rows[1], "Codex 和另外五家", "各家自己的登录")
    node(1, rows[1], "各家读取", "没装的也会占一行", (("B1", "中"),))
    node(2, rows[1], "调度", "多久问一次", (("C4", "低"), ("C5", "低")))
    node(3, rows[1], "合成一份快照", "每次更新整份换掉")
    node(0, rows[2], "本机会话日志", "几 GB 到几十 GB")
    node(1, rows[2], "日志扫描", "扫完才放行画面", (("B2", "中"),))
    node(2, rows[2], "价格和合计", "按目录价折算")
    node(3, rows[2], "上下文占用", "分母对几个模型是错的", (("C2", "中"),))
    node(4, rows[2], "战绩和设置", "读屏和键盘有断点", (("B8", "中"),))
    node(0, rows[3], "Claude Code 通知", "十几种，不只是在等你")
    node(1, rows[3], "钩子脚本", "不看是哪一种", (("A1", "高"),))
    node(2, rows[3], "会话状态", "批准后不会清掉", (("A2", "高"),))
    node(3, rows[3], "提醒规则", "只看那一刻人在不在", (("A3", "高"),))
    node(4, rows[3], "系统通知和推送", "落点、测试、去看看", (("B4", "中"), ("B7", "中"), ("B9", "低")))
    for y in rows:
        for c in range(4):
            s.line([(xs[c] + cw + 3, y + bh / 2), (xs[c + 1] - 3, y + bh / 2)], arrow=True)
    s.rect(40, 740, 1240, 86, SOFT, None, 10)
    s.text(58, 768, "装和更新", 17, DEEP, True)
    x = 58
    for name, code, level in (("安装盘说明", "A6", "高"), ("Homebrew 卸载", "B5", "中"),
                              ("自动构建", "C6", "中"), ("交接文档", "C7", "低")):
        s.badge(x, 785, code, level)
        s.text(x + 46, 802, name, 15)
        x += 46 + width(name, 15) + 44
    s.text(x, 802, "自动更新：没发现要修的", 15, GREEN, True, room=1262 - x)
    legend(s, 866)
    s.save("1-architecture.svg", "数据从来源到界面的四条路，和每一格上的审计编号")


def user_path():
    s = Sheet(1320, 800, "2 用户路径", "一个第一次听说它的人，从下载到卸载。圆点越红，越容易在这一步放弃或不再信它。")
    stages = [
        ("下载安装", "高", [("A6", "高", "让他点「始终允许」，可那个框不会出现")], "说明和实际一致，三句话讲完"),
        ("第一次打开", "中", [("B3", "中", "图标被刘海挡住，没有别的门"), ("B2", "中", "要等日志扫完，战绩先显示 $0.00"),
                         ("B1", "中", "没装 Codex 也有一行坏掉的样子")], "自动打开一次面板，额度先出来"),
        ("第一天干活", "高", [("A1", "高", "每轮说完 60 秒后，都喊「在等你」"), ("A2", "高", "批准之后还在催"),
                         ("B6", "中", "这时看不出 62% 是剩还是用")], "只有真的卡住才叫，批准就停"),
        ("离开座位", "高", [("A3", "高", "先走开，它后来才问：手机收不到"), ("B9", "低", "推送填错也不说")], "离座满五分钟还在等，就推一次"),
        ("第二天早上", "高", [("A4", "高", "换过登录，测速从头来，周预测说不准"), ("A5", "中", "被拒绝一次，点刷新也没用")],
         "记录接得上，第一天就敢下结论"),
        ("更新和卸载", "中", [("B5", "中", "彻底卸载后，留下的钩子每次都报错")], "先移除钩子再卸载，不留报错"),
    ]
    cw, gap = 192, 17.6
    top = 128
    s.line([(40 + cw / 2, top + 22), (40 + 5 * (cw + gap) + cw / 2, top + 22)], LINE, 4)
    for n, (name, level, bad, good) in enumerate(stages):
        x = 40 + n * (cw + gap)
        cx = x + cw / 2
        s.circle(cx, top + 22, 22, LEVEL[level])
        s.text(cx, top + 29, str(n + 1), 20, "#FFFFFF", True, "middle")
        s.text(cx, top + 74, name, 18, INK, True, "middle", room=cw)
        s.rect(x, 224, cw, 330, "#FFFFFF", LINE, 10)
        s.text(x + 14, 250, "现在", 15, RED, True)
        y = 264
        for code, lv, words in bad:
            s.badge(x + 14, y, code, lv)
            y = s.para(x + 14, y + 45, words, cw - 28, 15, INK, most=3) + 2
        assert y < 562, (name, y)
        s.rect(x, 572, cw, 122, PALE[GREEN], GREEN, 10)
        s.text(x + 14, 598, "改后", 15, GREEN, True)
        s.para(x + 14, 624, good, cw - 28, 15, INK, most=3)
    end = legend(s, 746)
    s.text(end + 20, 746, "一步里取最重的一条给圆点上色", 15, GREY)
    s.save("2-user-path.svg", "从下载到卸载六段路，每段现在的问题和改后的样子")


def waiting():
    s = Sheet(1320, 780, "3 等待提醒，改前改后", "同一段半小时：你起身，Claude 来要权限，你回来批准，命令跑完。")
    x0, x1, span = 230, 1270, 30

    def px(m):
        return x0 + (x1 - x0) * m / span

    events = [(0, "你起身"), (2, "它要权限"), (5, "算你离座"), (12, "你回来点允许"), (22, "它说完了"), (26, "你开始打字")]
    for n, (m, name) in enumerate(events):
        s.line([(px(m), 178), (px(m), 640)], LINE, 1.5, dash="4 4")
        s.text(px(m), 142 + 24 * (n % 2), f"第 {m} 分　{name}", 15, INK, True, "start" if n in (0, 2) else "middle")

    def lane(y, name, bars, h=44):
        s.text(40, y + 28, name, 16, INK, True, room=180)
        s.rect(x0, y, x1 - x0, h, "#FFFFFF", LINE, 6)
        for a, b, colour, words in bars:
            s.rect(px(a), y, px(b) - px(a), h, colour, None, 6)
            s.text((px(a) + px(b)) / 2, y + 28, words, 15, "#FFFFFF", True, "middle", room=px(b) - px(a) - 8)

    s.rect(24, 190, 1272, 200, PALE[RED], None, 12)
    s.text(40, 218, "现在", 18, RED, True)
    lane(232, "菜单栏「在等你」", [(2, 12, GREEN, "真的在等"), (12, 22, RED, "A2 已经批准，还在催"), (23, 26, RED, "A1 误报")])
    lane(302, "手机推送", [])
    s.text(px(12.4), 330, "A3 第 2 分那一刻你「还在」，之后不再看，所以一直没有推", 15, RED, True, "middle", room=900)
    s.rect(24, 410, 1272, 200, PALE[GREEN], None, 12)
    s.text(40, 438, "改后", 18, GREEN, True)
    lane(452, "菜单栏「在等你」", [(2, 12, GREEN, "真的在等")])
    lane(522, "手机推送", [])
    s.circle(px(5), 544, 11, GREEN)
    s.text(px(5) + 22, 550, "推一次：离座满五分钟，还在等", 15, GREEN, True)
    y = 662
    for colour, words in ((GREEN, "提醒说的是真的"), (RED, "提醒说错了，或该来没来")):
        s.rect(40 if colour == GREEN else 220, y - 13, 26, 16, colour, None, 4)
        s.text(74 if colour == GREEN else 254, y, words, 15)
    s.text(40, 700, "A1 跑过钩子脚本，证实。A3 读代码，确定。A2 是推断，要在 Mac 上试一次，步骤在 HANDOFF。", 15, GREY)
    s.text(40, 732, "误报最多挂 30 分钟，除非你打字或这一轮结束。", 15, GREY)
    s.save("3-waiting-alert.svg", "一段三十分钟的时间线，对比菜单栏和手机推送在改前改后的表现")


def forecast():
    spec = importlib.util.spec_from_file_location("fc", HERE.parent / "forecast-check.py")
    fc = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fc)
    rates, ages = (0.5, 0.6, 0.7, 1.0, 1.5), (12, 24, 36, 48, 72, 96, 120)
    s = Sheet(1320, 640, "4 周预测，改前改后", "同一个人，用量完全匀速。格子里是 app 会说的话。改后 = A4 加 C1。")
    look = {"够用": (PALE[GREEN], GREEN), "缺口": (PALE[RED], RED), "说不准": ("#DEDAD3", GREY), "已用尽": (NAVY, "#FFFFFF")}
    s.text(40, 172, "每小时用掉", 15, GREY)
    s.text(150, 172, "真实结局", 15, GREY)
    for r, rate in enumerate(rates):
        y = 190 + r * 58
        s.text(40, y + 33, f"{rate}%", 18, INK, True)
        out = 100 / rate
        s.text(150, y + 32, f"剩 {100 - 168 * rate:.0f}%" if out > 168 else f"第 {out:.0f} 小时用完", 15, INK, room=130)
    for left, name, ring, step in ((292, "今天", 8, 1.0), (812, "改后", None, 0.1)):
        s.text(left, 136, name, 19, RED if name == "今天" else GREEN, True)
        s.text(left + 54, 136, "开窗后第几小时", 15, GREY)
        table = fc.table(ring, step, rates, ages)
        for c, age in enumerate(ages):
            s.text(left + c * 68 + 32, 172, str(age), 15, GREY, True, "middle")
        for r, rate in enumerate(rates):
            for c, word in enumerate(table[rate]):
                x, y = left + c * 68, 190 + r * 58
                fill, ink = look[word]
                s.rect(x, y, 64, 52, fill, None, 6)
                s.text(x + 32, y + 32, word, 15, ink, True, "middle", room=62)
    y = 520
    s.text(40, y, "今天：头 40 小时没有一次敢说「缺口」，因为测速记录只剩 8 小时。", 17, INK, True)
    s.text(40, y + 32, "改后：第一天就能说。贴着临界的 0.6% 也只在第 12 小时说不准。", 17, INK, True)
    s.text(40, y + 66, "分界是每小时 0.595%。假设用满 8 小时换一次新登录。数字由 forecast-check.py 按 1.7.1 的算法复算，不是 app 截图。", 15, GREY)
    s.text(40, y + 92, "用得忽快忽慢时，两边都会更常说「说不准」。", 15, GREY)
    s.save("4-weekly-forecast.svg", "五种用量在七个时刻的判决，今天和改后两张表")


def roadmap():
    s = Sheet(1320, 890, "5 先后顺序", "三批，各发一版。每批写明做完怎么算数。力气：小半天内，中一到两天。")
    s.rect(40, 120, 1240, 84, PALE[DEEP], DEEP, 10)
    s.text(58, 148, "开工前，等 Lee 定三件", 17, DEEP, True)
    s.text(58, 180, "① 从哪一批开始　② 说完了没动，算不算在等你　③ 选「菜单栏」还弹不弹通知（第二批才用到）", 16, INK, room=1204)
    batches = [
        ("第一批 · 1.7.2", "提醒说真话，测速不失忆", RED,
         [("A1", "高", "只有真的卡住才算在等你", "小"), ("A2", "高", "批准后立刻消失", "中"), ("A3", "高", "走开后推送发得出去", "中"),
          ("A4", "高", "换新登录不丢记录", "中"), ("C1", "中", "按真实精度预测", "小"), ("A5", "中", "被拒绝后还会再试", "小"),
          ("A6", "高", "说明和 README 改对", "小"), ("B5", "中", "卸载不留坏钩子", "小")],
         "四种通知各记对。离座五分钟推一次。隔一天，周额度窗口只剩一份记录。"),
        ("第二批 · 1.7.3", "第一次用不迷路", DEEP,
         [("B1", "中", "没装就不显示", "小"), ("B2", "中", "先出额度，再扫日志", "小"),
          ("B3", "中", "图标挡住还有门", "中"), ("B4", "中", "落点各是各的", "小"), ("B6", "中", "数字看得懂，换截图", "中"),
          ("B7", "中", "去看看回到终端", "中"), ("B8", "中", "读屏、键盘、对比度", "中"), ("B9", "低", "推送能自己试", "小")],
         "全新用户账户里走一遍，每一步都不用查说明。旁白能走完设置。"),
        ("第三批 · 1.8.0", "更准，更省，更好维护", GREY,
         [("C3", "中", "坏一个字段只丢一个", "中"), ("C2", "中", "上下文按模型算", "小"), ("C4", "低", "固定间隔真的固定", "小"),
          ("C5", "低", "退出、管道、定时器", "小"), ("C6", "中", "自动构建和第二台 Mac", "中"), ("C7", "低", "交接文档瘦身", "小")],
         "服务器坏一天，请求不超过 30 个。另一台 Mac 照着步骤能打出安装盘。"),
    ]
    cw, gap = 392, 32
    for n, (name, goal, colour, items, done) in enumerate(batches):
        x = 40 + n * (cw + gap)
        s.rect(x, 228, cw, 568, "#FFFFFF", LINE, 12)
        s.rect(x, 228, cw, 8, colour, None, 4)
        s.text(x + 18, 268, name, 20, INK, True)
        s.text(x + 18, 296, goal, 16, GREY)
        for k, (code, lv, words, size) in enumerate(items):
            y = 314 + k * 38
            s.badge(x + 18, y, code, lv)
            s.text(x + 68, y + 18, words, 16, room=250)
            s.text(x + cw - 18, y + 18, size, 15, GREY, False, "end")
        s.rect(x + 14, 676, cw - 28, 106, PALE[GREEN], None, 8)
        s.text(x + 28, 702, "做完怎么算数", 15, GREEN, True)
        s.para(x + 28, 728, done, cw - 56, 15, INK, most=2)
        if n < 2:
            s.line([(x + cw + 4, 500), (x + cw + gap - 4, 500)], arrow=True)
    s.text(40, 830, "批内顺序：A1 先于 A3，否则手机会被误报刷屏。A4 和 C1 一起做。B5 的补丁要赶在下一次发版之前，所以放第一批。", 15, INK)
    legend(s, 864)
    s.save("5-roadmap.svg", "三批改动的条目、力气、做完的标准")


if __name__ == "__main__":
    for draw in (architecture, user_path, waiting, forecast, roadmap):
        draw()
    print("五张图都画好了，没有放不下或压住的字")
