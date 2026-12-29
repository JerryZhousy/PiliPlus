<div align="center">
    <img width="140" height="140" src="assets/images/logo/logo.png">
    <h1>PiliPlus graygoo fork</h1>
    <p>基于 <a href="https://github.com/lemonteaau/PiliPlus">lemonteaau/PiliPlus</a>（上游为 <a href="https://github.com/bggRGjQaUbCoE/PiliPlus">PiliPlus</a>），每天定时通过 GitHub Actions 同步更新。</p>
    <p>
        <a href="https://github.com/JerryZhousy/PiliPlus/stargazers"><img src="https://img.shields.io/github/stars/JerryZhousy/PiliPlus" alt="GitHub Stars"></a>
        <a href="https://github.com/JerryZhousy/PiliPlus/releases"><img src="https://img.shields.io/github/downloads/JerryZhousy/PiliPlus/total" alt="Downloads"></a>
    </p>
</div>

## 本仓库的改动

以下内容在 `lemonteaau/PiliPlus` 基础上叠加，主要围绕音频体验、播放稳定性、分享跳转和个人发版维护。

### 仅下载音频与本地播放

移植 PR #2960。下载面板新增「仅下载音频」勾选项，勾选后只缓存音频轨。播放设置新增「缓存音频点击进入音乐播放器」，默认关闭；打开后，点击离线缓存的音频文件会直接进入音乐播放器播放。

### 分享菜单跳转官方客户端

移动端（Android 和 iOS）在视频（UGC、PGC）、音频、专栏、动态和直播间的分享菜单里新增了「在Bilibili中打开」。未检测到哔哩哔哩官方客户端时会弹出提示。

### 音频播放与回退修复

为 gRPC 音频流补发 `Referer` 请求头（通过 mpv 的 `referrer` 属性），减少 `bilivideo` 镜像节点返回 HTTP 403 导致的卡顿。同时补齐了去重后的 CDN 候选和 PlayURL 回退、零时长播放完成保护、并发初始化保护以及播放时长响应式显示，播放中忽略非致命 mpv 警告。播放列表缺少锚点稿件时，自动回退到 UP 主投稿列表。

### 线程撕裂者防视频轨冻结

使用线程撕裂者代理期间，把 mpv 的 `network-timeout` 从默认的 5 秒放宽到 60 秒，避免代理重试还没结束时单条轨道被提前丢弃。同时恢复 `video-pts` 冻结检测：音频进度仍在推进但画面卡住时，播放器按指数退避在当前位置重载视频，并带有健康运行重置、已播完保护和结尾 5 秒保护。详见 [docs/thread-ripper.md](docs/thread-ripper.md)。

### 界面与存储修复

视口尺寸变化时，保留推荐、热门、直播、番剧、动态、分区排行和「我的」页面的列表滚动位置。设备尺寸为空时跳过把默认偏好值写入存储。

### 同步、构建与更新源

每天北京时间 10:00（02:00 UTC）通过 [sync-upstream.yml](.github/workflows/sync-upstream.yml) 同步 `lemonteaau/PiliPlus` 的提交，原上游的 `sync-upstream-build.yml` 定时任务已停用。应用内检查更新指向 `JerryZhousy/PiliPlus` 的 Releases，过滤草稿和预发布版本，结合构建号、构建时间和提交哈希判断是否需要更新，并允许跳过某个 tag。

## 继承自 lemonteaau/PiliPlus 的改动

除了以下三项，其余功能与原版相同，见[原版介绍](https://github.com/bggRGjQaUbCoE/PiliPlus#readme)。

- 线程撕裂者：移植 [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper)，选项在「设置 → 音视频设置」，实现细节见 [docs/thread-ripper.md](docs/thread-ripper.md)。
- 空降助手：原来的 bsbsb.top 已关停，默认改用 [BilibiliSponsorBlock 社区](https://github.com/BilibiliSponsorBlock)维护的服务器，主域名连不上时自动换备用域名，需要在「设置 → 其它设置」里打开。
- 启动立刻有推荐：每次使用时在后台提前缓存下一批首页推荐和封面，下次冷启动直接显示，默认开启，可在「设置 → 推荐流设置」里关闭。

## 下载

本仓库的自动发版工作流 [android-release.yml](.github/workflows/android-release.yml) 在 `main` 分支推送（忽略 `**.md`、`.gitignore`、`.github/ISSUE_TEMPLATE/**` 和 `.github/workflows/sync-upstream.yml`）或手动触发时运行，目前只构建并发布 Android `arm64-v8a` APK。

到 [Releases](https://github.com/JerryZhousy/PiliPlus/releases/latest) 下载 `PiliPlus_<版本>_arm64-v8a.apk`（Release tag 格式为 `v<上游基础版本>-graygoo.<提交计数>`）。

包名为 `com.graygoo.piliplus`，可以与原版以及 `lemonteaau/PiliPlus`（`com.lemontea.piliplus`）同时安装，数据互不相通。

本仓库不自动构建 `armeabi-v7a`、`x86_64`、iOS、Windows、macOS 或 Linux 产物；如果需要这些平台，请前往 [lemonteaau/PiliPlus Releases](https://github.com/lemonteaau/PiliPlus/releases/latest) 或自行构建。

## 致谢

- [lemonteaau/PiliPlus](https://github.com/lemonteaau/PiliPlus)：本仓库直接同步的上游分支。
- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)：原始上游项目，源自 [PiliPalaX](https://github.com/orz12/PiliPalaX) 和 [pilipala](https://github.com/guozhigq/pilipala)。
- [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper)：多线程下载的来源（[MIT 许可](docs/licenses/bilibili-thread-ripper.txt)）。
- [BilibiliSponsorBlock](https://github.com/BilibiliSponsorBlock)：空降助手的社区[服务器](https://github.com/BilibiliSponsorBlock/server)和[浏览器插件](https://github.com/BilibiliSponsorBlock/plugin)。
- [SponsorBlock](https://github.com/ajayyy/SponsorBlock)：空降助手的原型项目。

## 许可

[GPL-3.0](LICENSE)，与上游相同。仅供学习和测试，与哔哩哔哩官方无关。
