# `Git` 子仓运行态记录清理工具

![Jobs出品，必属精品](https://picsum.photos/1500/400)

<!-- jobs-toc:start -->
<!-- jobs-toc:source {"v":2,"token":"[toc]"} -->
<details>
<summary>📚 目录（点击展开 / 收起）</summary>

- [🔥 前言](#jobs-toc-heading-1)
- [一、用途](#jobs-toc-heading-2)
- [二、运行方式](#jobs-toc-heading-3)
- [三、注意事项](#jobs-toc-heading-4)

</details>
<!-- jobs-toc:end -->

---

## <span id="jobs-toc-heading-1" data-jobs-toc="v2">🔥 <font id=前言>前言</font></span><!-- jobs-toc:heading-end -->

> 当前总行数：28（有效行，不计空行、以 # 开头的行和代码围栏行，代码正文计入）

本工具用于清理 Git 子仓中的运行态跟踪记录，同时保留本地真实文件。执行前应先确认当前仓库范围和待处理路径。

## <span id="jobs-toc-heading-2" data-jobs-toc="v2">一、用途 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

这个工具用于处理“大 Git 管多个小 Git / 子模块”的仓库结构中，运行态目录被误加入 Git 跟踪的问题。

典型场景：

- 子仓库里出现 `codex配置文件夹/`、`.codex/sessions/`、`.codex/logs*.sqlite` 等运行态文件。
- 提交时出现大量 `D`、`A`、`M`，导致正常配置改动被运行缓存淹没。
- 外层仓库只应该记录子模块指针，但子模块自己的索引里混入了 Codex 缓存、插件缓存、会话记录、sqlite 状态库。

脚本只做两类动作：

1. 给外层仓库和子仓库补齐 `.gitignore` 运行态忽略规则。
2. 对已经被 Git 跟踪的运行态路径执行 `git rm --cached`，只从索引移除，不删除本地真实文件。

---

## <span id="jobs-toc-heading-3" data-jobs-toc="v2">二、运行方式 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

双击运行：

```shell
【MacOS】🧹清理Git子仓运行态记录.command
```

终端运行：

```shell
./'【MacOS】🧹清理Git子仓运行态记录.command/【MacOS】🧹清理Git子仓运行态记录.command'
```

也可以先只预览，不改索引：

```shell
DRY_RUN=1 ./'【MacOS】🧹清理Git子仓运行态记录.command/【MacOS】🧹清理Git子仓运行态记录.command'
```

---

## <span id="jobs-toc-heading-4" data-jobs-toc="v2">三、注意事项 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

- 脚本不会创建提交，不会推送远端。
- 脚本不会删除真实文件，只会让 Git 停止跟踪运行态文件。
- 真正提交前建议分别检查外层仓库和被清理的子仓库：

```shell
git status --short
git -C '【MacOS】💻JobsCodexConfigs' status --short
```

**终端配色保护：** 独立运行时，在支持完整保存与恢复配色的交互终端中临时使用黑底白字及统一强调色；正常结束、失败或可捕获中断后恢复进入前的配色，不修改终端全局偏好或 Shell 启动配置。不支持完整保护、无交互终端、`NO_COLOR`、既有纯文本模式和 Sourcetree 场景不切换配色，并沿用纯文本输出约定。强制终止（如 `kill -9`）无法由脚本自身保证恢复，请使用运行时显示的独立恢复入口。

<a id="🔚" href="#一用途" style="font-size:17px; color:green; font-weight:bold;">我是有底线的➤点我回到首页</a>
