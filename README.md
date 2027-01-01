# Novoline Phone Sync — HarmonyOS NEXT

HarmonyOS NEXT 版 Novoline 手机同步 App（ArkTS）。把客户端的 Radar、Notifications 和 HUD
（PotionEffect / UserInfo / ArmorHUD）通过 USB 实时镜像到手机上；手机连上后客户端会隐藏本地这些元素。

## 工作原理

```
PC 客户端 (Novoline)                             手机 (本 App)
  PhoneSync 模块                                  EntryAbility -> SyncService
  ├─ hdc fport tcp:18877 tcp:18877                 └─ TCP 0.0.0.0:18877
  └─ 每 ~100ms POST /sync (JSON)  ────────────────>  解析 -> 页面显示
                                                       返回 200 -> 客户端隐藏本地元素
```

- 客户端会在启用 **Phone Sync** 时自动执行 `hdc fport tcp:18877 tcp:18877`（也会尝试 `adb forward`）
- 数据协议与 Android 版一致（`/sync` POST JSON，端口 18877）

## 构建

用 **DevEco Studio** 打开本目录（需要 HarmonyOS SDK API 26 / HarmonyOS 7.0）。

也可以命令行构建（需要 Command Line Tools for HarmonyOS）：

```
hvigorw assembleHap --no-daemon
```

产物：`entry/build/default/outputs/default/entry-default-signed.hap`

## 使用

1. 手机开启 **开发者模式** + **USB 调试**，USB 连接电脑
2. 安装并打开 App（会自动开始在 18877 端口监听，并保持屏幕全屏横屏）
3. 在客户端里（Misc 分类）启用 **Phone Sync** 模块
4. 手机显示雷达 + 坐标 + 通知 + 药水 + UserInfo + 护甲，客户端里对应内容自动隐藏

## 界面

- 左：状态、正方形雷达（黑底、十字线、彩色圆点）、玩家坐标 `名字 (x, y, z)`
- 右：User Info、Notifications、Potion Effects、Armor、Start / Stop 按钮

雷达点颜色跟客户端 Tab 列表里玩家名字的颜色一致（`#RRGGBB` 由客户端发送）。
坐标是**相对你自己**的（`dx, dy, dz`）。

## JSON 协议

```json
{
  "ts": 1234567890,
  "hud": {
    "userinfo": "Build - 1.0 | UID - 1234",
    "armor": [{"slot": 3, "name": "Diamond Helmet", "damage": 300, "maxDamage": 363, "stackSize": 1}],
    "potions": [{"name": "Speed", "level": 2, "duration": 4567}]
  },
  "notifications": [{"title": "Novoline", "message": "Enabled Vision", "type": "SUCCESS", "delay": 2000}],
  "radar": {
    "active": true,
    "yaw": 90.0,
    "range": 30,
    "players": [{"name": "Steve", "dx": 1.2, "dy": 0.0, "dz": -0.3, "color": "#FF5555"}]
  }
}
```

服务端会按字节解析 HTTP 请求，限制头部为 16 KiB、JSON body 为 1 MiB，并严格校验
`Content-Length` 和 UTF-8。格式错误、非法 UTF-8、超限请求会返回 `400`，未在 5 秒内收完整请求会返回
`408`。客户端停止推送超过 5 秒后，手机会清空过期雷达、通知和 HUD 内容。

## 目录结构

```
AppScope/                         应用级配置与图标
entry/
  src/main/
    module.json5                  模块配置（entry / 权限 / 页面）
    ets/
      entryability/EntryAbility.ets   横屏、全屏、启动服务
      model/Radar.ets                 JSON 解析 + 颜色解析
      service/SyncService.ets         TCP 18877 服务器（/sync）
      pages/Index.ets                 雷达 Canvas + 信息面板
    resources/                      资源
build-profile.json5               工程构建配置（compatibleSdkVersion 26.0.0）
hvigorfile.ts / oh-package.json5  构建脚本与依赖
push.bat / pull.bat               双击推送 / 拉取脚本
```

## 脚本

- `push.bat` — 自动提交并推送（`push.bat "message"` 自定义信息，`-NoCommit` 只推不提交）
- `pull.bat` — 拉取（`-Rebase` / `-NoRebase`）

两个脚本都会优先走代理 `127.0.0.1:7890`，失败自动重试直连。
