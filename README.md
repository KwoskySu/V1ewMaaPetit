# V1ewMaaPetit

> [!WARNING]
> **本项目已停止更新与维护。**
> 作者不再进行后续版本适配、功能更新、Bug 修复，亦不再处理 Issue 与 Pull Request。现有开源代码按现状保留，仍可自由查看、下载并按下方说明自行部署使用。

**托管服务已经停止。** 本项目现有源码已全部开放，作者不再提供服务器、账号、在线同步或安装包下载。为避免影响游戏环境，已移除可能被滥用的自动操作代码。账本采集、渔获看板、分析、日志及手机通知仍可自行部署使用。

《星布谷地》[MaaPetit](https://github.com/architect9331/MaaPetit) 的自托管渔获看板，支持总览、渔获分析、收益估算、鱼塘河钓、实时日志和多秘钥管理。

**[项目公告](https://xbgdf.kwoskysudec.org/)** · [部署](#部署) · [接入采集端](#接入采集端) · [公网访问](#公网访问)

**完整开源版**　Windows 2.2.7 · Android 2.2.6 · [AGPL-3.0-only](LICENSE)

电脑采集本机 MaaPetit 账本和脱敏钓鱼日志，上传到自己的看板服务器。网页、Windows 和安卓可以同时查看同一空间。项目免费，默认只连接本机。

| 源码 | 内容 |
| --- | --- |
| [服务端](server.py) · [秘钥与权限](dashboard_keys.py) · [统计](fishing_report.py) | Python、SQLite、多空间、试用、二次密码、实时状态与升级接口 |
| [网页](web/) | 首页、管理后台、下载、渔获分析、收益与 2.8 秒日志刷新 |
| [Flutter 客户端](flutter-app/) | Windows 采集与看板、Android 看板、通知栏、应用内更新 |
| [采集适配](publisher.py) · [同步工作进程](sync_worker.py) | Python 采集、账本、脱敏、断线恢复与补传 |
| [部署示例](deploy/) · [测试](tests/) | Caddy、systemd、Docker Compose、服务端与客户端验证 |

[从源码构建两端](flutter-app/README.md) · [第三方与素材说明](NOTICE.md)

**权限**　有效常用秘钥和试用秘钥默认可查看、采集各自空间。自托管升级保留已有秘钥的限制。如确实需要一次性为所有有效空间补齐查看、上报权限，请先备份，再用 `--grant-existing-space-rights` 启动一次。该选项会让原来的只读秘钥也能写入自己的账本。

## 快速运行

安装 Python 3.10 或更高版本，打开终端，在源码根目录执行 `python server.py --state ./state`。浏览器访问 [管理后台](http://127.0.0.1:8787/fishing/admin)，首次启动生成的独立口令位于 `state/管理员口令.txt`。请勿将状态目录上传到 GitHub。

## 部署

在项目目录运行以下任一方案。首次启动会创建空数据库和随机管理员口令，无需填写示例账号。

```sh
git clone https://github.com/KwoskySu/V1ewMaaPetit.git
cd V1ewMaaPetit
```

### 方案一 · Python

使用 Python 3.10 或更高版本。基础看板只依赖标准库。下面的命令会在当前终端启动服务。

**Linux / macOS**

```sh
python3 server.py --state "$HOME/.local/share/vmp" --port 8787
```

**Windows PowerShell**

```powershell
python .\server.py --state "$env:LOCALAPPDATA\V1ewMaaPetitServer" --port 8787
```

在上面指定的状态目录中打开 `管理员口令.txt`。保持终端运行，停止时按 Ctrl+C。再次启动请使用相同的状态目录。

### 方案二 · Docker Compose

需要 Docker 和 Compose v2。数据保存在名为 `dashboard-data` 的 Compose 卷中。

```sh
docker compose up -d --build
docker compose ps
docker compose exec dashboard cat /state/管理员口令.txt
```

最后一条命令会在终端显示管理员口令，请在私密环境运行。更新时执行 `git pull --ff-only` 和 `docker compose up -d --build`。保留数据卷，避免使用 `down -v`。

### 首次登录

| 入口 | 地址 |
| --- | --- |
| 首页 | [http://127.0.0.1:8787/](http://127.0.0.1:8787/) |
| 管理后台 | [http://127.0.0.1:8787/fishing/admin](http://127.0.0.1:8787/fishing/admin) |
| 渔获看板 | [http://127.0.0.1:8787/fishing/](http://127.0.0.1:8787/fishing/) |
| 健康检查 | [http://127.0.0.1:8787/healthz](http://127.0.0.1:8787/healthz) 返回 `{"ok":true}` |

1. 使用管理员口令进入后台，点「新建秘钥」，勾选查看与上报权限。建议选择随机高强度秘钥并立即保存。
2. 用刚生成的秘钥登录看板，首次登录时设置二次密码。管理员口令只用于后台。
3. 备份管理员口令后可移走明文口令文件。请勿删除状态目录中的 `server.json` 和 `dashboard.sqlite3`，备份时先停止服务并保存整个状态目录。不要将其放到网站目录或提交到 Git。

## 接入采集端

- **Windows** 在 V1ewMaaPetit 中添加秘钥。与服务同机时填 `http://127.0.0.1:8787/fishing`，选择运行中的 MaaPetit 和对应钓鱼账本，开启同步。
- **其他电脑或手机** 使用自建站的 HTTPS 地址，例如 `https://fish.example.org/fishing`。使用同一把秘钥和二次密码登录。这里的 `127.0.0.1` 始终指当前设备。
- **网页** 打开自建站的 `/fishing/`。首次部署没有渔获属于正常情况。采集电脑离线后可查看上次同步的记录。
- **可选下载区** 如有可分发且与版本清单相符的安装包，可在项目根目录创建 `downloads/`，放入 `V1ewMaaPetit.exe` 或 `V1ewMaaPetit.apk` 后重启服务。未提供安装包不影响登录与同步。

## 公网访问

默认只把端口开放给本机。使用独立域名并将整个站点交给 HTTPS 反向代理，保留 `/fishing/` 路径。以下以宿主机运行 Caddy 为例，把 `fish.example.org` 换成自己的域名。

```caddyfile
fish.example.org {
    reverse_proxy 127.0.0.1:8787 {
        header_up X-Real-IP {remote_host}
    }
}
```

**Docker** 在 `compose.yaml` 旁创建 `.env`，写入以下两行后重新执行 `docker compose up -d`。

```dotenv
VMP_PUBLIC_URL=https://fish.example.org
VMP_TRUST_PROXY=1
```

**Python** 将 `--public-url https://fish.example.org --trust-proxy` 追加到启动命令。

只有在后端仅允许可信代理接入、且代理覆盖 `X-Real-IP` 时才启用代理信任。不要直接暴露 8787 端口。公网入口应使用域名访问，健康检查地址为 `/healthz`。

## 开发与验证

- 在项目根目录运行 `python -m unittest discover -s tests -p "test_*.py"`。Windows 如需测试历史采集器，请先安装 `desktop-app/requirements.txt`。服务端运行本身不依赖这些包。
- 执行 `flutter test --no-pub` 和 `flutter analyze --no-pub` 前，先在 `flutter-app` 运行 `flutter pub get`。
- HTTPS 自建站可以安装 `requirements.txt` 中的可选二维码依赖。下载页由本站提供文件，重启时计算摘要。独立的 [SuAutoFish](https://github.com/KwoskySu/SuAutoFish) 安装器是可选项，不包含在客户端更新中。
- `desktop-app` 和 `mobile-app` 同时保存历史 1.x 实现以供查阅。当前双端从 `flutter-app` 构建。历史 APK 不支持当前二次密码流程，勿用于新部署。旧版 Python 定时任务仅供已有独立发布配置使用，新部署直接用 Windows 客户端开启采集。

## 许可

本项目为非官方社区工具，代码使用 [GNU AGPL-3.0-only](LICENSE)。如果通过网络提供修改后的版本，请将环境变量 `VMP_SOURCE_URL` 指向该版本完整对应源码的公开 HTTPS 地址，供用户通过页面的「项目源码」入口获取。游戏名称、商标及第三方素材归各自权利人所有。
