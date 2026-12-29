<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/cover.webp">
  <img src="docs/images/temple-threads.webp" width="100%" alt="Temple Threads 菜单栏演示，5 个侧聊属于两个主会话，运行数量从 3 个降到 1 个。">
</picture>

<p align="center">
  <strong>关掉 Codex 侧聊窗口，完成时收到通知，点一下就能回到原会话。</strong>
</p>

<p align="center">
  <a href="#安装">安装</a> &nbsp; · &nbsp;
  <a href="#自动关注">自动关注</a> &nbsp; · &nbsp;
  <a href="#找回侧聊">找回侧聊</a> &nbsp; · &nbsp;
  <a href="#外观">外观</a> &nbsp; · &nbsp;
  <a href="#本地看板">本地看板</a> &nbsp; · &nbsp;
  <a href="#隐私">隐私</a> &nbsp; · &nbsp;
  <a href="README.md">English</a>
</p>

你让 Codex 同时修复结账页面闪烁、测试 Apple Pay、排查慢查询。关掉侧聊窗口后，想知道哪件事做完了，又得逐个打开看一遍。

**Temple Threads** 把这些状态放进 Mac 菜单栏。看到 `3/5`，就知道关注的 5 个侧聊里还有 3 个在跑。点开可以按主会话查看进度和计时。一轮任务结束时，点击 macOS 通知就能回到对应的侧聊。

## 安装

需要 **macOS 15 或更新版本**、有本地侧聊记录的 Codex 桌面版和 Xcode Command Line Tools。缺少命令行工具时，先运行 `xcode-select --install`。

```sh
git clone https://github.com/nateEc/temple-threads.git
cd temple-threads
make install
```

安装脚本在本机编译应用，放入 `~/Applications`，并让菜单栏应用和本地看板随当前用户登录自动启动。无需 `sudo`。

1. 点击菜单栏里的 **0/0**，选择 **Add side chats…**。
2. 展开主会话，勾选想关注的侧聊，点击 **Save changes**。
3. 如果想收到 macOS 提醒，允许通知后点击 **Test alert**，试试能否从通知跳回 Codex。

首次安装时，关注列表为空。手动添加已有侧聊时不会补发历史通知。安装程序会检查两个进程是否正常运行，并确认端口 8764 上的看板属于本次安装。升级时若启动失败，会恢复之前的安装。

## 自动关注

**同一个项目，选一次就够了。** 打开 **Add side chats…**，在主会话右侧的 **Auto Watch** 一列选好模式，点击 **Save changes** 生效。

| 模式 | 关注范围 |
| --- | --- |
| Manual | 只关注手动勾选的侧聊。 |
| **New side chats**（默认） | 保留已选项，自动加入保存之后在该主会话下新建的侧聊。 |
| All side chats | 加入该主会话下现有和未来的全部侧聊，包括搜索时隐藏的条目。 |

第一次在某组里勾选侧聊时，默认选中 **New**。从 v1.2 升级后，应用首次启动时会保留原来的选择，并为这些主会话开启 **New**。其他组保持手动模式。旧侧聊重新活跃也不会被自动加入。

取消勾选可以单独排除某条侧聊。切回 **Manual** 会停止自动添加，保留已选项。菜单栏应用每 3 秒检查一次新侧聊和标题变化，重新打开时也会补上退出期间新建的侧聊。

## 未读红点

<p align="center"><img src="docs/images/unread.png" width="429" alt="通知关闭时，菜单栏图标和已完成的侧聊旁都显示红点，另一条侧聊仍在运行。"></p>

**关掉系统通知，也能看到哪条侧聊跑完了。** 有新结果时，菜单栏图标和对应的侧聊旁都会出现红点。在选择器里，折叠的主会话也会显示红点，展开即可看到具体是哪条侧聊。

只展开菜单会保留红点。从菜单或通知打开某条侧聊，只清除这一条的红点。如果已经在 Codex 里看过结果，可以直接点菜单或选择器里侧聊旁的红点，或右键点击菜单中的侧聊，选择 **Mark as read**。

重启后仍会保留未读状态。重新开启通知时，应用不会补发静音期间已记录的提醒。

## 找回侧聊

![选择器按主会话显示 Auto Watch 模式，展开后可对照侧聊的创建日期与最近活动时间](docs/images/side-chats.png)

**关掉的侧聊也能找到。** 只要 Codex 本地历史里还有记录，就能按标题、创建日期、ID 或 `codex://threads/…` 链接搜索。粘贴主会话链接会展开所属侧聊，粘贴侧聊链接可以精确定位。

**遇到同名会话时**，对照创建日期和最近活动时间。悬停还能看到完整时间和会话 ID。

| 选择窗口中的操作 | 快捷键 |
| --- | --- |
| 聚焦搜索框 | ⌘ F |
| 切换全部主会话与已选侧聊 | ⌘ 1 / ⌘ 2 |
| 清空搜索 | Esc |
| 保存关注列表 | ⌘ S |
| 打开外观设置 | ⌘ , |
| 关闭窗口并放弃未保存的改动 | ⌘ W |

## 外观

点菜单栏里的 **Appearance…**，打开 **Follow Codex**，菜单面板、侧聊选择器和看板就会跟随 Codex 桌面端的配色与字体。关闭开关，之前手动选好的外观就会回来。

![浅色 Catppuccin 主题的实时预览，界面字体选用 Avenir Next，计时器选用 Menlo](docs/images/appearance.png)

- **白天和晚上各选一套。** 提供 29 个 Codex 主题系列，共 28 套深色、16 套浅色，另保留 Temple Threads 原版绿。分别选好深浅色主题，再点 **System**，就能随 macOS 自动切换。
- **边选字体边看效果。** 搜索 Mac 上已安装的字体。用 **UI font**（11–16 px）调整标题和标签，用 **Code font**（8–24 px）调整计时器、最近活动时间和看板计数。缺少某款字体时，应用会改用本机可用的字体，不会下载字体。
- **更改自动保存。** 看板在下一次检查时更新。点 **Reset to defaults** 可恢复原版绿和默认字体，关注列表保持不变。

## 本地看板

![本地看板按两个主会话分组，5 个侧聊中有 3 个正在运行](docs/images/dashboard.png)

点 **Dashboard**，或在同一台 Mac 上打开 [127.0.0.1:8764](http://127.0.0.1:8764/)。看板适合放在副屏上，点击标题即可打开对应会话。关掉浏览器后仍能收到菜单栏应用发出的通知。

应用每 3 秒检查一次，记录每个侧聊最近结束的一轮任务 ID。两次检查之间开始又结束的短任务也能被发现。如果同一侧聊在这段时间内结束了多轮，只报告最近一轮的结果，包括完成、失败或中断。

*截图和动图均使用示例会话，由应用的实际界面渲染。*

## 隐私

- **只读访问 Codex。** 选择器和自动关注功能从 `~/.codex/state_5.sqlite` 读取会话名称、归属和时间。看板从 `~/.codex/thread_history_1.sqlite` 读取任务状态等元数据。两者都不会写入 Codex 数据库。
- **按需同步外观。** 只有打开 **Follow Codex** 才会读取 `~/.codex/config.toml` 中的外观设置。应用把当前深浅模式、三种颜色、字体名和字号写入关注列表旁的 `appearance.json`。看板状态接口只附带这些外观字段。
- **本机存储。** 关注列表和规则保存在 `~/Library/Application Support/Temple Threads/tracked.json`，前一份备份保存在同目录的 `tracked.previous.json`。外观偏好、未读状态和上次检查到的任务 ID 存在 macOS 偏好设置中。无分析埋点，无需注册或 API 密钥。
- **本机可见。** 看板只监听 `127.0.0.1:8764`。同一台 Mac 上的其他程序也能读取状态接口。会话标题可能包含提示词内容并出现在系统通知中，共享屏幕前可隐藏通知预览。

## 维护

| 操作 | 在仓库目录执行 |
| --- | --- |
| 更新并保留关注列表 | `git pull --ff-only && make install` |
| 只编译，不安装 | `make build` |
| 运行测试 | `make test` |
| 卸载应用和两个登录启动项 | `make uninstall` |

卸载会保留关注列表和偏好设置。点击 **Quit** 会退出菜单栏应用，下次手动打开或登录时恢复。本地看板由独立的登录启动项管理。

<details>
<summary><strong>常见问题</strong></summary>

- **一直显示 Reconnecting** — 菜单里会显示原因和上次成功检查的时间，可点击 **Retry** 重试。如果看板无法启动，请检查端口 8764 是否被占用，再在当前 Mac 用户的终端中重新执行 `make install`。
- **关注列表无法读取** — 如果有备份，可以在菜单里点击 **Restore…** 恢复。应用会在同一目录保留损坏文件的副本。
- **侧聊缺失或状态滞后** — 仅支持本机有记录的侧聊。Codex 异常退出后，最后一轮可能仍显示运行中。Codex 更新也可能改变内部数据库结构。
- **收不到通知** — 查看系统设置 → 通知 → Temple Threads 以及专注模式设置。至少选中一个侧聊后，再试 **Test alert**。
- **链接无法打开** — 确认已安装 Codex 桌面版，并能打开 `codex://` 链接。

</details>

## 参与改进

[提交问题](https://github.com/nateEc/temple-threads/issues/new) 时请附上 macOS 和 Codex 版本以及复现步骤。请先遮挡截图中的私人标题和 ID，避免上传会话数据库或关注列表。

[MIT 许可证](LICENSE) · 独立社区项目，与 OpenAI 无隶属关系。
