#!/usr/bin/env python3
"""Core/Forecast.swift 的判决逻辑，用 Python 复算一遍（2026-12-29，对照 1.7.1）。

用途：看「测速记录只剩 8 小时」和「误差按 ±1% 算」各自改变多少判决。
跑法：python3 forecast-check.py
"""
H = 3600
WEEK = 168 * H


def verdict(samples, now, reset, length, step):
    """samples: [(秒, 已用百分比)]，最后一条就是现在。step: 读数的误差（代码里固定为 1）。"""
    trip = reset - now
    horizon = max(min(max(trip / 4, 1200), length / 4), 1200)
    recent = [s for s in samples if samples[-1][0] - s[0] <= horizon]
    span = recent[-1][0] - recent[0][0]
    climb = recent[-1][1] - recent[0][1]
    if len(recent) < 2 or span < 600 or climb < 0:
        return "还在采样"
    hours = span / H
    low, high = max(0, climb - step) / hours, (climb + step) / hours
    left = 100 - samples[-1][1]
    shortest = left / high * H
    longest = left / low * H if low > 0 else float("inf")
    if longest < trip and span >= min(horizon, trip) / 4:
        return "缺口"
    return "够用" if shortest >= trip else "说不准"


def table(ring_hours, step, rates, ages):
    rows = {}
    for rate in rates:
        row = []
        for age in ages:
            if rate * age >= 100:
                row.append("已用尽")
                continue
            start = 0 if ring_hours is None else max(0, age - ring_hours)
            samples = [(t, round(rate * t / H, 1)) for t in range(start * H, age * H + 1, 600)]
            row.append(verdict(samples, age * H, WEEK, WEEK, step))
        rows[rate] = row
    return rows


if __name__ == "__main__":
    rates, ages = (0.5, 0.6, 0.7, 1.0, 1.5), (12, 24, 36, 48, 72, 96, 120)
    print("周额度窗口，匀速消耗。真实答案：每小时低于 0.595% 才够用。")
    for name, ring, step in (("今天：记录 8 小时，误差 ±1%", 8, 1.0),
                             ("只修记录（A4）：完整，误差 ±1%", None, 1.0),
                             ("只修误差（C1）：记录 8 小时，误差 ±0.1%", 8, 0.1),
                             ("两样都修：完整，误差 ±0.1%", None, 0.1)):
        print("\n" + name + "\n速率\\开窗后小时 " + "  ".join(f"{a:>4}" for a in ages))
        for rate, row in table(ring, step, rates, ages).items():
            print(f"{rate}%/时          " + "  ".join(row))
