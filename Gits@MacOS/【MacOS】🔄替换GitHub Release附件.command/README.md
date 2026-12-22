# macOS Release 附件替换入口

![Jobs出品，必属精品](https://picsum.photos/1500/400)

<!-- jobs-toc:start -->
<!-- jobs-toc:source {"v":2,"token":"[toc]"} -->
<details>
<summary>📚 目录（点击展开 / 收起）</summary>

- [🔥 前言](#%E5%89%8D%E8%A8%80)
- [一、运行与依赖](#run)
- [二、确认、产物与验证](#safety)
- [三、运行规则补充（脚本统一）](#jobs-toc-heading-4)

</details>
<!-- jobs-toc:end -->

---

## 🔥 <span id="前言">前言</span>

> 当前总行数：21（有效行，不计空行、以 # 开头的行和代码围栏行，代码正文计入）

本目录提供可双击的 macOS 原生 [zsh](https://www.zsh.org/) 脚本：[【MacOS】🔄替换GitHub Release附件.command](<./【MacOS】🔄替换GitHub Release附件.command>)。完整功能、按键、参数、备份恢复和限制见 [上级 README](../README.md)。

## 一、<span id="run">运行与依赖</span> <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a>

使用 macOS 系统 `/bin/zsh`，依赖 Git、[GitHub CLI](https://cli.github.com/)、[jq](https://jqlang.org/) 与 [fzf](https://github.com/junegunn/fzf)。先完成 `gh auth login --hostname github.com`，账号须有目标仓库写权限。缺少 gh / jq / fzf 时，安装交互及 Homebrew 边界见 [本页依赖准备](#required-dependencies)。

双击 `.command`，或在本目录终端运行；分支和 Tag 可同时省略，改为交互选择：

```shell
"./【MacOS】🔄替换GitHub Release附件.command" \
  main \
  v1.0.0 \
  --repo-dir "../../目标仓库" \
  --source-dir "../../目标仓库/Releases/v1.0.0"
```

上述目录是示例，换成实际已有目录。只读查看帮助：

```shell
"./【MacOS】🔄替换GitHub Release附件.command" --help
```

## 二、<span id="safety">确认、产物与验证</span> <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a>

先回车确认用途，再依次选择仓库、远端、分支、Release 和同名附件。附件列表按 `←` 返回新附件目录；目录输入按 `←` 或输入 `:back` 回到上一选择器；多选 `Enter` 勾选 / 取消、`Space` 确认、`Ctrl+A` 全选、`Ctrl+D` 清空、`Esc` 取消。空选不执行。备份完成后只有精确大写 `YES` 才开始删除旧附件并上传。

日志、来源快照、旧附件、下载校验文件和 `RESTORE.txt` 保留在显示出的系统临时运行目录。中断或失败不自动回滚，先核对远端再审查恢复命令。其余附件、Release 元信息和 Tag 提交均受完整快照校验保护；并发窗口及部分完成风险见 [备份恢复说明](../README.md#backup-recovery)。

当前通过静态和隔离回归，以及真实终端 fzf 操作验证；未通过该脚本实际覆盖远端。脚本可以单独复制使用，配套文档建议一并保留。

**终端配色保护：** 独立运行时，在支持完整保存与恢复配色的交互终端中临时使用黑底白字及统一强调色；正常结束、失败或可捕获中断后恢复进入前的配色，不修改终端全局偏好或 Shell 启动配置。不支持完整保护、无交互终端、`NO_COLOR`、既有纯文本模式和 Sourcetree 场景不切换配色，并沿用纯文本输出约定。强制终止（如 `kill -9`）无法由脚本自身保证恢复，请使用运行时显示的独立恢复入口。

## <span id="jobs-toc-heading-4" data-jobs-toc="v2">三、<span id="required-dependencies"><span id="required-dependencies"><span id="required-dependencies">运行规则补充（脚本统一）</span></span></span> <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

本轮按所选职责准备必要依赖；健康工具直接复用，缺失/损坏才条件获取并刷新当前进程路径后复检。临时网络失败持续重试，Ctrl+C/EOF 或确定的本地、版本、许可错误停止；只读、未选及卸载不因检查触发安装。原生GUI安装、系统权限、目标SDK构建与设备流程尚待对应系统实机验证。

Homebrew 下载按当前公网出口选源。仅中国大陆出口优先测试清华和中科大镜像。境外和地区未知时只测官方线路，低速或失败重试也不访问大陆镜像。跳过更新且无需下载时不探测。保留用户显式源，不改全局配置。 交互终端的退出码零绿、非零红，日志为纯文本。

<a id="🔚" href="#前言" style="font-size:17px; color:green; font-weight:bold;">我是有底线的➤点我回到首页</a>
