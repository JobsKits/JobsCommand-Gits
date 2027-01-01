# `【WindowsOS】🌐双击配置Git动态代理`

![Jobs出品，必属精品](https://picsum.photos/1500/400)

<!-- jobs-toc:start -->
<!-- jobs-toc:source {"v":2,"token":"[toc]"} -->
<details>
<summary>📚 目录（点击展开 / 收起）</summary>

- [🔥 前言](#jobs-toc-heading-1)
- [一、运行方式](#jobs-toc-heading-2)
- [二、执行流程](#jobs-toc-heading-3)
- [三、依赖、日志与风险](#jobs-toc-heading-4)
- [四、验证边界](#jobs-toc-heading-5)

</details>
<!-- jobs-toc:end -->

---

## <span id="jobs-toc-heading-1" data-jobs-toc="v2">🔥 <font id=前言>前言</font></span><!-- jobs-toc:heading-end -->

> 当前总行数：24（有效行，不计空行、以 # 开头的行和代码围栏行，代码正文计入）

配置当前用户 Git 动态入口；系统代理可达优先、不可达再直连，支持检查与精确恢复。

对应 [MacOS 原入口](<../../Gits@MacOS/【MacOS】🌐双击配置Git动态代理.command/README.md>)。Windows 使用 [**PowerShell**](https://learn.microsoft.com/powershell/) 5.1+ 与 [**Git for Windows**](https://gitforwindows.org/)，不依赖 Homebrew、zsh、AppleScript 或 iOS 模拟器。

## <span id="jobs-toc-heading-2" data-jobs-toc="v2">一、运行方式 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

双击同目录 `【WindowsOS】🌐双击配置Git动态代理.cmd`，或在 PowerShell 中执行：

```powershell
& '.\【WindowsOS】🌐双击配置Git动态代理.ps1'
```

只读检查可传 `-Mode Check`，恢复可传 `-Mode Restore`；直接运行默认为 `Menu`。

## <span id="jobs-toc-heading-3" data-jobs-toc="v2">二、执行流程 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

- 双击后回车安装；C 只读检查；R 精确恢复。首屏说明侵入性配置范围、流量走向与恢复方式。
- 仅安装当前用户 PATH 与独立 Git shim，备份将要修改的值和运行文件；不改系统代理、VPN、项目 remote 或固定 http.proxy。
- 系统代理可达时优先，关闭或不可达时再尝试直连。选定线路后，按原参数运行 Git 一次。
- 单目标 HTTP(S) 推送的两条线路都不可达时，原命令按 2、4、8、最多 15 秒的间隔重新探测。连接 VPN 后任务可自动继续，也可用 Ctrl+C 取消。将 `JOBS_GIT_PUSH_WAIT_FOR_NETWORK` 设为 `0` 可关闭等待。显式代理、代理旁路及代理认证保留原有边界。 等待期间目标或显式代理变更时，重新发起推送。
- 恢复只还原本工具实际修改且当前值仍符合记录的项目；并发改动发生冲突时停止。当前用户运行文件与快照位于 LocalAppData 下 JobsGitNetworkStrategy。
- Windows 机器 PATH 可能优先于用户 PATH；用安装输出的 OpenGitCmd.cmd / OpenGitPowerShell.cmd，或把 Sourcetree 自定义 Git 选择到实际 shim。退出并重启应用后复检。

## <span id="jobs-toc-heading-4" data-jobs-toc="v2">三、依赖、日志与风险 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

运行需要 Windows PowerShell 5.1（Desktop）。仅安装或更新代理时，排除自身 shim 后检查原生 Git，缺失时自动安装，旧版升级至官方稳定版，复检失败即停止。检查、恢复和日常 Git 转发不触发安装。`Scripts/` 携带完整独立运行核心，不依赖 OS@Extension 的安装位置；审计、状态与精确恢复快照位于用户 LocalAppData 的 `JobsGitNetworkStrategy`。这会修改用户级 PATH，配置前必须阅读首屏。

## <span id="jobs-toc-heading-5" data-jobs-toc="v2">四、验证边界 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

已进行本机 PowerShell Parser 静态检查与隔离 Git 夹具验证；未真实创建远端、生成私人密钥、上传视频、安装代理、提交或推送。Windows 资源管理器双击、OpenSSH 服务、GitHub 登录和 Sourcetree 实机行为仍需 Windows 验收。



<!-- JOBS_TERMINAL_STYLE_V1:BEGIN -->

> Windows 终端配色保护：支持完整颜色查询的交互控制台会先保存当前会话默认前景、背景与16色色表，再临时使用黑底白字和统一强调色；正常结束、业务失败及可捕获中断后恢复。用户运行中自行改动的颜色保留并提示，不修改用户主题、共享 Profile、注册表或全局策略。快照不包含进入前任意叠加的临时文字样式。非控制台、重定向、`NO_COLOR`、Sourcetree 及无法可靠保存／恢复颜色的环境保持原状态或降级为纯文本。

> `.cmd`／`.bat` 入口内嵌完整会话守护：黑底白字及强调色保护就绪或明确降级后才开始业务，全部退出路径同步等待恢复回执；同时核对父进程身份。原 PowerShell／Python 启动命令和业务参数不经过再次解析，保护初始化后恢复进入时的延迟扩展模式，原业务自己的 `setlocal` 保留；嵌套 PowerShell 复用同一会话保护。守护脚本只写入本轮系统临时目录，成功恢复后清理控制文件。

> 强制结束进程或终端崩溃无法保证自动恢复。恢复失败时保留并提示本轮 `%TEMP%\JobsTerminalStyle-<PID>-*.ps1` 恢复脚本，需在原控制台核对后运行；不要通过重置用户配置恢复。`-ExecutionPolicy Bypass` 如被入口使用，仅作用于本次子进程，不持久修改策略。

> 验证范围：已完成 PowerShell 语法、参数／退出与隔离生命周期核验；Windows 原生控制台的显示、按键与 `Ctrl+C` 实机验证尚未完成。

<!-- JOBS_TERMINAL_STYLE_V1:END -->

<a id="🔚" href="#前言" style="font-size:17px; color:green; font-weight:bold;">我是有底线的➤点我回到首页</a>
