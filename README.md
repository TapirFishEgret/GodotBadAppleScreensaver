# Bad Apple!! Screensaver for Godot 4

一个专为 Godot 4 打造的摸鱼/彩蛋屏幕保护插件。当玩家/开发者在游戏中发呆（长时间无操作）时，屏幕上就会蹦出经典的 **Bad Apple!!**！

---

## 特性

- **双模式**：
  - **IMAGE 模式**：播放 Theora (`.ogv`) 视频，自带 Shader 黑透/白透抠像处理。
  - **TEXT 模式**：超低开销的 1-bit 二进制数据流字符画，音频对齐同步渲染。
- **毛玻璃背景**：自带全屏模糊 Shader，不遮挡原本画面的同时营造高级磨砂质感。
- **智能待机检测**：支持鼠标死区检测，晃动鼠标或按下任意键自动淡出退出。
- **高度可配置**：支持反色（Invert）、自定义等待时间、自定义字体及颜色等。
- **即插即用**：既可以作为全局 Autoload（全局屏保彩蛋），也可以单场景挂载。

---

## 目录结构

建议将插件文件放置在以下路径：

```text
res://addons/bad_apple_screensaver/
├── assets/
│   ├── bad_apple.ogg          # 音频文件
│   ├── bad_apple.ogv          # 视频文件
│   └── bad_apple_text.bin     # 字符画二进制数据文件
├── bad_apple_screensaver.tscn # 屏保场景
└── bad_apple_screensaver.gd   # 核心逻辑脚本
├── plugin.cfg                 # 插件配置
└── plugin.gd                  # 插件启动脚本
```

---

## 快速上手

### 方式 1：作为插件
在插件菜单中打开本插件即可，摸鱼一定时间就会突然播放Bad Apple!!

### 方式 2：作为普通节点
直接将 `bad_apple_screensaver.tscn` 拖入你的主场景或任意 UI 场景中即可。

---

## 核心参数说明

在检查器（Inspector）中可以调节以下属性：

| 参数名 | 类型 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `mode` | `Enum` | `TEXT` | 屏保模式：`TEXT`（字符画） / `IMAGE`（视频） |
| `idle_timeout` | `float` | `60.0` | 触发屏保所需的无操作等待时间（秒） |
| `mouse_deadzone` | `float` | `5.0` | 鼠标晃动死区阈值（像素），防止微小抖动打断屏保 |
| `invert` | `bool` | `false` | 画面反色开关（黑底白字 ↔ 白底黑字） |
| `fade_time` | `float` | `0.4` | 淡入淡出动画过渡时长（秒） |
| `dismiss_on_any_input` | `bool` | `true` | 是否在收到任意输入（按键/点击）时立即退出屏保 |
| `debug_show_immediately`| `bool` | `false` | 开启后启动即展示屏保（仅供调试排查） |

---

## ⚠️ 导出特别注意

> **若使用 `TEXT`（字符画）模式打包发布游戏，必须配置此步骤！**

Godot 默认**不会**打包未知格式的非资源文件（如 `.bin` 文件）。如果不进行设置，打包后将无法读取字符画数据导致报错。

### 配置步骤：
1. 点击顶部菜单栏的 **项目 (Project)** -> **导出 (Export...)**。
2. 选中你的导出预设（例如 Windows Desktop / macOS / Web 等）。
3. 切换到 **资源 (Resources)** 选项卡。
4. 找到 **导出非资源文件/文件夹的过滤器 (Filters to export non-resource files/folders)**。
5. 在输入框中填入：
   ```text
   *.bin
   ```
   *(或者指定完整路径 `addons/bad_apple_screensaver/assets/*.bin`)*

完成上述设置后，再进行导出打包即可正常播放字符画彩蛋！

---

## 鸣谢 & 声明

- **Music & PV**：《Bad Apple!! feat. nomico》 / Alstroemeria Records / 上海爱丽丝幻乐团 (ZUN)
- 本插件仅供技术交流与娱乐彩蛋使用，相关音视频素材版权归原作者所有。
