# LinkParse API

自托管链接解析/下载服务。哨兵主节点 `https://sr.xolny.com/parse-api/`，电脑中继（中国 IP，B站/小红书等区域受限平台自动回退）`http://100.116.45.120:8710`。

鉴权：所有端点（除 `/health`、`/openapi.json`）需请求头 `X-API-Token: <token>`。Token 在哨兵 `/opt/linkparse/config.json`（App「我的」页填入）。

## 端点

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/health` | 健康检查 → `{"ok":true,"version":"1.0.0"}` |
| GET | `/openapi.json` | OpenAPI 3 规格 |
| POST | `/parse` | `{"url": "..."}` → 标题/封面/平台/格式列表（每项含 `watermark: clean\|watermarked`，默认排序无水印优先、画质降序） |
| POST | `/download` | `{"url","format_id"?,"format_url"?,"format_ext"?,"target"?}` → 201 任务对象 |
| GET | `/tasks` | 任务列表 |
| GET | `/tasks/{id}` | 任务详情（状态/文件直链/错误） |

下载目标 `target`：`sentinel`（哨兵 `/var/www/sr/dl/`，文件经 `https://sr.xolny.com/dl/<id>/` 取回）、`pc`、`nas_webdav`、`nas_smb`（NAS 目标需在服务端 `config.json` 的 `targets` 中启用并填地址/账号，未配置时任务 `nas_result` 返回 `target not configured`）。

## 解析策略

- 通用：yt-dlp 2026.12.12 `-J` 提取；哨兵失败自动回退电脑中继（Tailscale）。
- 抖音：iesdouyin 分享页 SSR 解析，`playwm`（带水印）与 `play`（无水印）双地址并列，默认无水印；不可见视频（作者限制/审核）返回明确错误。
- GitHub：Release 资产直列。
- 磁力/m3u8/直链：透传，下载走 aria2。
- 小红书：需 App 分享的完整链接（含 xsec_token）；图文笔记无视频流时返回中文提示。服务端支持 `cookies_file` 配置（Netscape 格式）提升成功率。

## NAS 对接

1. NAS 上开 WebDAV 或 SMB 共享。
2. 哨兵 `/opt/linkparse/config.json`：`targets.nas_webdav = {"enabled": true, "url": "http://<nas>/dav/linkparse", "username": "...", "password": "..."}`，或 `targets.nas_smb = {"enabled": true, "mount_path": "/mnt/nas/linkparse"}`（哨兵先挂载 SMB 到该路径）。
3. `webhook_url` 填 NAS/其他系统的回调地址，任务完成时 POST 任务 JSON（含文件直链）。
4. NAS 同网段可直连电脑中继或哨兵 API（监听地址/端口在 `config.json` 的 `listen_host/listen_port` 可配）。
5. `systemctl restart linkparse` 生效。

## 运维

- 哨兵：`systemctl status|restart linkparse`；配置 `/opt/linkparse/config.json`（600）；任务 `/opt/linkparse/tasks.json`。
- 电脑中继：计划任务 `MuseLinkParseRelay`（登录自启），程序 `C:\muse-work\linkparse\`。
- nginx：`/parse-api/` 反代 8710，`/dl/` 静态下载目录；备份 `~/sr-nginx.bak-20261218-linkparse`。
