# Photoshop IconResources.idx / *.dat 资源格式

适用于 Photoshop CC ~ 2026（macOS 实测版本：Photoshop 2026，文件位于
`Adobe Photoshop 2026.app/Contents/Resources/`）。
格式结论经本机 2405 条记录全量解析 + 6577 处偏移字段交叉验证。

> 格式事实来源：对真实文件的反向工程 + 开源参考项目
> [PSIRM](https://github.com/CoolCat467/PSIRM)（GPL-3.0，仅用于学习格式事实，
> pspe 为独立的 Swift 原创实现，未复制其代码）。

## 文件组成

```
IconResources.idx        索引：头部 + 4 个 dat 名槽 + N 个 368 字节定长记录
PSIconsLowRes.dat        低分辨率图像数据（rtype 0）
PSIconsHighRes.dat       高分辨率图像数据（rtype 1）
PSIconsXLowRes.dat       扩展低清（splash 未使用）
PSIconsXHighRes.dat      扩展高清（splash 未使用）
```

2026 版实测大小：idx 885,586 B = 34（头部）+ 4×128（dat 槽）+ 2405×368（记录），
整除无尾随数据。

## idx 布局

| 区域 | 大小 | 内容 |
|---|---|---|
| 头部 | 34 B | 明文 `Photoshop Icon Resource Index 1.0\n`（以 `\n` 结尾） |
| dat 名槽 ×4 | 128 B each | dat 文件名，`\0` 补齐，**第 127 字节固定为 `\n`** |
| 记录 ×N | 368 B each | 见下 |

## 记录（368 B，小端 u32）

| 偏移 | 字段 | 含义 |
|---|---|---|
| 0–47 | name | 资源名，`\0` 结尾（如 `SplashBackground`） |
| 48 | w_low | 低清图宽（px） |
| 52 | w_high | 高清图宽 |
| 64 | h_low | 低清图高 |
| 68 | h_high | 高清图高 |
| 112 | off_low | 低清 PNG 在 dat[0] 中的起始偏移 |
| 136 | off_low_old | 旧低清偏移（遗留字段，可为 0） |
| 144 | off_high | 高清 PNG 在 dat[1] 中的起始偏移 |
| 168 | off_high_old | 旧高清偏移（可为 0） |
| 240 | size_low | 低清 PNG 字节数 |
| 264 | size_low_old | 旧低清大小（可为 0） |
| 272 | size_high | 高清 PNG 字节数 |
| 296 | size_high_old | 旧高清大小（可为 0） |

- 未列出的偏移均为保留字段（多数为 0；部分资源记录内有其他数据，
  解析时只按名定位、整块 368 B 读写、仅更新已知字段，保留字段原样不动）。
- `off = 0` 表示该变体不存在（如 SplashBackground 之外多数 splash 只有高清变体）。
- blob 校验：`dat[di][off : off+size]` 以 PNG 魔数 `\x89PNG\r\n\x1a\n` 开头，
  IHDR（偏移 16 起，大端两个 u32）宽高与记录 w/h 字段一致，
  `IEND` 结束于 `off + size - 8`。

## splash 相关资源（2026 实测）

| 记录名 | Low | High | 说明 |
|---|---|---|---|
| `SplashBackground`（record 380） | 766×516, 390,260 B | 1532×1032, 1,383,280 B | **主启动画面** |
| `StaticImageSplash`（record 439） | — | 1548×873, 50,816 B | 35 周年复古彩蛋画面 |
| `BetaSplash`（record 1024） | — | 1500×666, 1,786,681 B | Beta 版启动画面 |

## 替换算法

1. **等长/更小回写（首选，零索引改动）**：新 PNG ≤ 原 size 时，
   在 dat 原偏移处写入新 PNG，尾部补 `\0` 至原 size；
   idx 完全不动（偏移不变、dat 总长不变）。
2. **追加（新 PNG 超长时）**：将新 PNG 写到 dat 文件尾部，更新目标记录对应变体的 `off/size` 字段。其他资源的偏移和原有数据保留。
3. 写入后对 .app 执行 ad-hoc 重签：`codesign --force --sign - <app>`。
