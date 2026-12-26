# BackgroundLock

[English](README.en.md) · [下载 Mac 版](https://github.com/csonxx/background-lock/raw/refs/heads/main/downloads/BackgroundLock-arm64.zip)（Apple 芯片，macOS 15+）

我想让 Codex 继续干活，自己先去吃个饭。Mac 怎么锁屏？

比如让 Codex 用 Computer Use 挨个打开网页，把价格填到 Excel 里。锁屏了，它可能就点不了了。不锁，旁人动下键鼠，又容易打断它。

所以做了个类似屏保的小工具。屏幕上只留个时钟，把本机的键鼠操作拦下来。Mac 实际没锁，Codex 在后面接着干活。

![后台锁屏](docs/zh-Hans.png)

## 怎么用

1. 解压打开，点「输入权限」，给「辅助功能」和「输入监控」授权。
2. 让 Codex 在空白文档里每 5 秒写一行，持续一分钟。中途点「试用 30 秒」，自己也敲几个字。时间到了，看看文档里是不是只有 Codex 写的。
3. 没问题就设个 6 到 12 位的数字密码，点「立即遮屏」。回来按一下 Return，看到提示再输密码，最后再按一下 Return。出现安全输入警告时别输密码。

怕自己出不来，留了个紧急退出。**同时按住 ⌃ ⌥ ⇧ ⌘ 8 秒**。默认开启，别人也能用，可以关掉。真要防人，还是用 Mac 自带的锁屏。

点「护眼」可以设工作多久、休息多久。遮屏期间不弹提醒。右下角切换中英文。

下载版是本机签名，没做 Apple 公证。想自己编译的话，装好 Xcode，在项目目录跑 `./build-app.sh`，生成的 App 在 `dist/`。
