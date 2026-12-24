# 改造指南网站与国内镜像源部署说明

本仓库 `site/` 目录是一个 **100% 零外部依赖的纯静态网站**（无外部 CDN 脚本、无远程字体、所有图片均使用相对路径 `./assets/*`），可以原样托管在任何静态托管平台或国内镜像节点。

---

## 一、3 种访问与镜像方案

### 1. GitHub Pages 官方源站（已自动部署）
仓库已内置 `.github/workflows/deploy-pages.yml`，每次推送 `main` 分支中 `site/` 的改动都会自动构建发布：

- **默认地址**：`https://beatsad.github.io/etc-desk-switch/`

### 2. 国内高速静态镜像（推荐叠加）
如果你希望国内读者直连秒开，可以在任意支持 Git 仓库导入的静态托管平台上直接绑定本仓库，**无需修改一行代码**：

| 平台 | 推荐配置 |
| :--- | :--- |
| **腾讯 EdgeOne Pages** | 导入 `BeatsAD/etc-desk-switch` → 构建命令留空 → 输出目录填 **`site`** |
| **Cloudflare Pages** | 导入 `BeatsAD/etc-desk-switch` → Framework preset 选 `None` → Build output directory 填 **`site`** |
| **任意静态空间 / Nginx** | 直接上传整个 `site/` 目录即可离线/内网访问 |

### 3. 站内克隆 & 安装包镜像源切换
网站顶栏与 Bento 卡片均内置实时镜像源切换器，支持：
- `gh-proxy`（`https://gh-proxy.com/`）
- `ghfast`（`https://ghfast.top/`）
- `jsDelivr`
- `GitHub 官方直连`
- **自定义镜像前缀**（自动持久化到浏览器 `localStorage`）

切换后，页面上的所有 `git clone` 命令与 Release 下载链接会立即联动更新。

---

## 二、本地预览

```bash
python3 -m http.server -d site 8080
# 浏览器打开 http://localhost:8080
```
