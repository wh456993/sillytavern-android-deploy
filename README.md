# SillyTavern 酒馆部署脚本（Android / Linux）

一个 POSIX shell 脚本，用菜单方式在手机上部署和启动 [SillyTavern](https://github.com/SillyTavern/SillyTavern)。
支持 ZeroTermux / Termux 环境以及 Debian 类 Linux 容器，不需要 root。

```sh
酒馆        # 打开控制台菜单
```

## 功能

- 菜单式操作：数字键 + 回车，无需记命令
- 首次运行 `sh 酒馆.sh setup` 或菜单选 `1` 时，脚本依次执行：存储权限检查（仅 Termux）、安装快捷命令 `酒馆` / `jiuguan`、确定主程序来源、准备 Node、执行 `npm install`、启动服务
- 下载与安装前对候选源测速，显示速度数值，由用户输入序号选择（回车 = 选速度最高的一项）：
  - Termux 软件源：清华 TUNA、中科大 USTC、北外 BFSU、南大 NJU、南方科大 SUSTech、官方
  - GitHub 源：ghfast.top、gh-proxy.com、ghproxy.net、github.com 直连
  - npm 源：淘宝 npmmirror、腾讯云、华为云、npm 官方
  - Debian 环境的 Node 下载源：npmmirror、nodejs.org
- 6 个预设版本 + 自定义仓库（见下表）
- 切换 / 重装版本时备份并恢复 `~/SillyTavern/data`
- 等待类步骤（`pkg update`、`pkg install`、解压、`npm install`）显示预计耗时说明、滚动进度条和已等待时间

### 预设版本

| # | 名称 | 仓库 | ref |
| --- | --- | --- | --- |
| 1 | 官方稳定版 | `SillyTavern/SillyTavern` | `release` 分支 |
| 2 | 官方固定版 1.19.1 | `SillyTavern/SillyTavern` | `1.19.1` 标签 |
| 3 | 官方开发版 | `SillyTavern/SillyTavern` | `staging` 分支 |
| 4 | 官方简体中文版 | `SillyTavern/SillyTavern` | `release` 分支（包内自带 `public/locales/zh-cn.json`） |
| 5 | SillyTavern-Patch | `JiYeHuanXiang/sillytavern-patch` | `main` 分支（第三方社区分支） |
| 6 | STC-MOD | `zhaiiker/SillyTavernMOD` | `release` 分支（第三方社区分支） |
| 7 | 自定义仓库 | 用户输入 | GitHub / Gitee 链接或 `owner/repo`；不写分支时查询默认分支 |

### 命令行参数

```sh
sh 酒馆.sh            # 打开菜单
sh 酒馆.sh setup      # 同菜单 1：初始化 + 部署，完成后进入菜单（别名 deploy）
sh 酒馆.sh start      # 启动
sh 酒馆.sh stop       # 停止
sh 酒馆.sh status     # 状态
sh 酒馆.sh env        # 环境信息
sh 酒馆.sh version    # 切换 / 重装版本
```

## 快速开始

1. 安装 ZeroTermux（装好后先不要点更新）。
2. 将 `酒馆.sh` 与 `SillyTavern/` 文件夹放到 `/sdcard/Download/酒馆部署包/`。
3. 在终端执行：

```sh
termux-setup-storage; until [ -d /sdcard/Download ]; do sleep 1; done; sh "/sdcard/Download/酒馆部署包/酒馆.sh" setup
```

4. 完成后输入 `酒馆` 打开菜单；浏览器访问 `http://127.0.0.1:8000`。

完整步骤、测速地址、目录说明与常见问题见 [docs/部署方法.md](docs/部署方法.md)。

## 验证范围

- 已验证：`dash -n` / `bash -n` 语法检查；在 Debian 13 容器里跑过版本选择、自定义仓库解析、各源测速与选择、固定版 1.19.1 的下载与解压（解压后 `package.json` 版本为 1.19.1）、进度条函数、快捷命令的写入与调用。
- 已验证（部分）：在真机 ZeroTermux 里跑过 `setup`（存储授权、软件源测速写入 `sources.list`、安装快捷命令）。Termux 下的 Node 安装、`npm install` 与启动流程尚未在此仓库记录完整实机结果。
- 界面语言由浏览器语言或界面内 设置 → Language 决定，服务端不强制设置中文。

## 许可

Apache License 2.0，见 [LICENSE](LICENSE)。

本仓库只包含部署脚本，不包含 SillyTavern 程序本体；主程序按所选仓库地址下载，版权归各自作者所有。预设中的第 5、6 项为第三方社区项目，与本脚本无关联。
