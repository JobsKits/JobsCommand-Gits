# `【MacOS】⚙️双击生成Github远程仓库URL.command`

![Jobs出品，必属精品](https://picsum.photos/1500/400)

<!-- jobs-toc:start -->
<!-- jobs-toc:source {"v":2,"token":"[toc]"} -->
<details>
<summary>📚 目录（点击展开 / 收起）</summary>

- [🔥 前言](#jobs-toc-heading-1)
- [一、功能覆盖](#jobs-toc-heading-2)
- [二、运行方式](#jobs-toc-heading-3)
- [三、输入、选项与结果](#jobs-toc-heading-4)
- [四、环境与依赖](#jobs-toc-heading-5)
- [五、副作用、限制与日志](#jobs-toc-heading-6)
- [六、操作流程](#jobs-toc-heading-7)

</details>
<!-- jobs-toc:end -->

## <span id="jobs-toc-heading-1" data-jobs-toc="v2">🔥 <font id=前言>前言</font></span><!-- jobs-toc:heading-end -->

> 当前总行数：35（有效行，不计空行、以 # 开头的行和代码围栏行，代码正文计入）

- 脚本定位：在 GitHub 创建远端仓库，并输出、打开 API 返回的网页地址。

## <span id="jobs-toc-heading-2" data-jobs-toc="v2">一、功能覆盖 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

- 采用 Shell 脚本的原因：Shell 来自 [**macOS**](https://www.apple.com/macos/) 原生系统底层，虽然写法相对繁琐冗杂，但执行效率高，并且不需要额外介入 [**Ruby**](https://www.ruby-lang.org)、[**Python**](https://www.python.org) 等第三方运行环境，因此具备更好的移植性。
- 本自述文件对应脚本：`【MacOS】⚙️双击生成Github远程仓库URL.command`。
- 脚本位置：本目录中的同名 `.command`，从当前 README 所在目录运行。

| 范围 | 当前能力 |
| --- | --- |
| 目标 | 在 GitHub 创建远端仓库，并输出、打开 API 返回的网页地址。 |
| 能力 | 检查 Homebrew 与 jq；jq 缺失时执行 `brew install jq`；交互输入 GitHub 用户名、个人访问令牌和仓库名；用户名仅收集，API 根据令牌确定账户。 |
| 说明入口 | [同名主脚本](./【MacOS】⚙️双击生成Github远程仓库URL.command) |

## <span id="jobs-toc-heading-3" data-jobs-toc="v2">二、运行方式 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

推荐双击 `.command` 运行。终端方式如下：

```shell
chmod +x './【MacOS】⚙️双击生成Github远程仓库URL.command'
'./【MacOS】⚙️双击生成Github远程仓库URL.command'
```

脚本启动后显示内置说明并等待回车。后续选择与确认以本 README 的实际功能和副作用章节为准。

## <span id="jobs-toc-heading-4" data-jobs-toc="v2">三、输入、选项与结果 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

> **目的：** 在 GitHub 创建远端仓库，并输出、打开 API 返回的网页地址。

- 检查 Homebrew 与 jq；jq 缺失时执行 `brew install jq`。
- 交互输入 GitHub 用户名、个人访问令牌和仓库名。API 根据令牌确定账户。令牌输入与仓名页都可按左键回到实际上一页。
- 向 `https://api.github.com/user/repos` 发送 POST，只提交 `name` 字段；未提供 private/public 菜单。
- 用 jq 读取 `html_url`，在终端输出，并优先调用 `xdg-open`、否则 macOS `open`。

## <span id="jobs-toc-heading-5" data-jobs-toc="v2">四、环境与依赖 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

需要网络、curl、Homebrew 和 jq。令牌权限须允许创建目标账户仓库；没有专门的 dry-run 参数。

## <span id="jobs-toc-heading-6" data-jobs-toc="v2">五、副作用、限制与日志 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

- 交互终端中令牌输入不回显。令牌页按 `←` 返回用户名，仓名页按 `←` 返回令牌输入。首次输入令牌不能为空。
- 源码没有 HTTP 状态和 API 错误分支校验；输出 success 或 `null` 不代表远端一定创建成功，应核对网页与 API 错误。
- 该脚本会在账户创建真实仓库；不初始化本地仓库、不添加 origin、不提交或推送。
- 日志为系统临时目录中的 `【MacOS】⚙️双击生成Github远程仓库URL.log`，以脚本结束时打印的实际位置为准。脚本未保证业务命令全部 stdout / stderr 都写入日志。
- 本文按源码静态核对；没有执行真实创建、安装、删除、提交、密钥配置或远端操作。

## <span id="jobs-toc-heading-7" data-jobs-toc="v2">六、操作流程 <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a></span><!-- jobs-toc:heading-end -->

```mermaid
flowchart TD
    N0["检查依赖"] --> N1
    N1["输入账户与仓名"] --> N2
    N2["调用 GitHub API"] --> N3
    N3["输出并打开 URL"]
```

**终端配色保护：** 独立运行时，在支持完整保存与恢复配色的交互终端中临时使用黑底白字及统一强调色；正常结束、失败或可捕获中断后恢复进入前的配色，不修改终端全局偏好或 Shell 启动配置。不支持完整保护、无交互终端、`NO_COLOR`、既有纯文本模式和 Sourcetree 场景不切换配色，并沿用纯文本输出约定。强制终止（如 `kill -9`）无法由脚本自身保证恢复，请使用运行时显示的独立恢复入口。

Homebrew 下载按当前公网出口选源。仅中国大陆出口优先测试清华和中科大镜像。境外和地区未知时只测官方线路，低速或失败重试也不访问大陆镜像。跳过更新且无需下载时不探测。保留用户显式源，不改全局配置。 交互终端的退出码零绿、非零红，日志为纯文本。

<a id="🔚" href="#前言" style="font-size:17px; color:green; font-weight:bold;">我是有底线的➤点我回到首页</a>
