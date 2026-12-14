# V1ewMaaPetit

《星布谷地》[MaaPetit](https://github.com/architect9331/MaaPetit) 的自托管渔获看板。支持总览、渔获分析、收益估算、鱼塘河钓、实时日志和多秘钥管理。

**[打开演示站](https://xbgdf.kwoskysudec.org/)** · [部署](#部署) · [接入采集端](#接入采集端) · [公网访问](#公网访问)

这里只发布网页和服务端。部署后使用自己的数据库和管理员口令，不会自动连接演示站。Windows 与 Android 客户端可从演示站的下载区获取，接入自建站前请核对客户端中的服务器地址。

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

## 许可

本项目为非官方社区工具，代码使用 [GNU AGPL-3.0-only](LICENSE)。如果通过网络提供修改后的版本，请将环境变量 `VMP_SOURCE_URL` 指向该版本完整对应源码的公开 HTTPS 地址，供用户通过页面的「项目源码」入口获取。游戏名称、商标及第三方素材归各自权利人所有。
