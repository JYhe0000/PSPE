# pspe — macOS Adobe 启动图替换工具

## 应用界面预览

![](img/1.png)

把 Adobe 全家桶（Photoshop / Premiere Pro / After Effects 等）的启动画面换成你自己的图片。原生 Swift 实现，无第三方依赖。

- **一张图自动适配整组变体**：按每个变体真实像素尺寸做 center-crop cover，输出尺寸与原图逐像素一致。
- **自动备份 / 一键恢复**：首次替换前备份原始文件，随时还原。
- **支持两类资源**：
  - PNG 文件型（Premiere Pro、After Effects、Rush 等）：`Contents/Resources/**.png`
  - Photoshop 的 `IconResources.idx + PSIcons*.dat` 容器：解析索引、原地回写或追加并更新索引
- **安全**：写入 `/Applications` 与重签走系统管理员授权（osascript 弹窗）；替换后对 `.app` 做 ad-hoc 重签。
- 同时提供 **SwiftUI 图形界面** 与 **命令行**。

## 系统要求

- macOS 13 或更新版本
- 构建只需要 **Command Line Tools**（无需完整 Xcode）
- Swift 6.x 工具链（`swift --version` 可验证）

## 构建与运行

已打包的 `pspe.app` 可直接双击运行。需要重新编译时，从项目根目录执行：

```bash
cd source

# 开发期直接运行 GUI
swift run --scratch-path ../output/.build pspeApp

# 打包成可双击的 output/pspe.app
./scripts/make_app.sh          # release 构建
open ../output/pspe.app
```

打包脚本会把 GUI 和 CLI 一起放进 `pspe.app/Contents/MacOS/`。从项目根目录可运行：

```bash
output/pspe.app/Contents/MacOS/pspe list
```

## 使用

### 图形界面

1. 左侧列出本机识别到的 Adobe 应用（含版本、可替换组数、是否已有备份）。
2. 选择应用 → 选择启动画面组（主画面 / Beta / 附加画面）。
   右侧直接显示当前启动图。点“查看大图与导出”可将对应尺寸的画面保存为 PNG 模板。
3. 把图片拖进左侧面板，或点“选择图片…”。确认窗口会显示裁切后的替换效果，并可切换预览尺寸。
4. 检查效果后点“确认替换”。应用需先退出，系统可能要求管理员授权。点“取消”可放弃这次替换。
5. 想还原时点“恢复原始”。

> 第一次替换会备份原始资源到 `~/Library/Application Support/pspe/backups/<应用>-<版本>/`。
> 修改 bundle 会让原签名失效，工具会自动 `codesign --force --sign -` 做 ad-hoc 重签。

### 命令行

以下示例从项目根目录运行，使用应用包内的 CLI：

```bash
PSPE=output/pspe.app/Contents/MacOS/pspe

# 列出应用与启动图资源
"$PSPE" list

# 只生成计划，不写入（不需要授权，适合先验证）
"$PSPE" replace Photoshop ~/Pictures/splash.png --dry-run

# 替换（会弹管理员授权）
"$PSPE" replace Photoshop ~/Pictures/splash.png

# 指定组 / Beta 组
"$PSPE" replace Premiere ~/Pictures/splash.png --group pr_splash
"$PSPE" replace Photoshop ~/Pictures/splash.png --beta

# 恢复
"$PSPE" restore Photoshop
```

## 本机验证过的资源布局（2026 版）

| 应用 | 资源位置 | 变体 |
|---|---|---|
| Photoshop 2026 | `Contents/Resources/IconResources.idx` + `PSIconsHighRes.dat` 等 | `SplashBackground` 1x/2x、`StaticImageSplash`、`BetaSplash` |
| Premiere Pro 2026 | `Contents/Resources/png/` | `pr_splash` 1x/1.5x/2x，另有 beta / Rush 组 |

After Effects 等未安装的应用使用通用发现规则：在 `Contents/Resources` 递归匹配文件名含 `splash` 的图片，
按 `@2x` / `@3to2x` 后缀分组，忽略过小的图标类图片。若某版本布局特殊，会显示“未识别启动图”。

## Photoshop dat 格式与回写策略

格式说明见 [`docs/ps-idx-format.md`](docs/ps-idx-format.md)。要点：

- `idx` = 明文头 + 4 个 dat 名槽（128B）+ N 条 368B 定长记录；记录内含资源名、宽高、偏移、字节数。
- 新 PNG **不大于**原槽位：原地覆盖，尾部补零，索引完全不动。
- 新 PNG **大于**原槽位：把 blob 追加到 dat 尾部，同步更新记录的 `off/size` 字段（原地/追加可混用）。
- 写入前校验 PNG 魔数、IHDR 尺寸与索引记录一致，尺寸不符直接拒绝（避免应用启动崩溃）。

## 测试

当前环境（仅 Command Line Tools）没有可用的 XCTest 运行器，因此单元测试以独立可执行文件提供：

```bash
cd source
swift run --scratch-path ../output/.build pspe-selftest
```

自测覆盖真实 Photoshop 2026 索引解析、合成 idx/dat 的原地与追加回写，以及在临时 `.app` 上执行
Photoshop 和 Premiere 两类资源的替换、签名校验与逐字节恢复。真实 Adobe 应用的启动画面需要另行验证。

## 项目结构

```
  Package.swift     
  Sources/          
  Tests/            
  scripts/          # 分析脚本
  assets/           
  README.md         
  docs/             # 格式说明
  refs/             # 参考资料
  .build/           # SwiftPM 构建缓存
```

## 风险与说明

- 这是**修改已安装应用内部资源**的工具：升级 Adobe 应用后资源会恢复，需要重新替换；备份按“应用名-版本”存放。
- 不同 Adobe 版本/语言包资源布局可能变化，显式规则（PS/PR）+ 通用发现双轨兜底。
- 重签只做外层 `.app` 的 ad-hoc 签名，不触碰嵌套组件。若公司策略要求签名校验，请谨慎使用。
- 仅用于个人美化用途，请遵守 Adobe 软件许可协议。

## 许可证

本项目采用 GNU 通用公共许可证第 3 版（GPL-3.0-only），完整条款见 [LICENSE](LICENSE)。
