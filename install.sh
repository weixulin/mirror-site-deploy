#!/usr/bin/env bash
set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

echo -e "${CYAN}======================================================${NC}"
echo -e "${CYAN}   Reality 回落伪装站 (开源镜像分发站) 一键交互部署   ${NC}"
echo -e "${CYAN}======================================================${NC}"

if [ "$(id -u)" -ne 0 ]; then
    echo -e "${RED}[错误] 请使用 root 用户运行此脚本！${NC}"
    exit 1
fi

while true; do
    read -rp "1. 请输入用于伪装的域名 (需已解析到本机公网IP, 如 hk.example.com): " DOMAIN
    [ -n "$DOMAIN" ] && break
    echo -e "${YELLOW}域名不能为空，请重新输入。${NC}"
done

read -rp "2. 请输入本地回落监听端口 [默认: 8443]: " LOCAL_PORT
LOCAL_PORT=${LOCAL_PORT:-8443}

read -rp "3. 请输入用于申请 SSL 证书的邮箱 [默认: admin@${DOMAIN}]: " EMAIL
EMAIL=${EMAIL:-"admin@${DOMAIN}"}

echo -e "\n请选择 SSL 证书验证方式："
echo "  1) HTTP-01 验证 (最简单，要求域名已解析到本机且 80 端口未被占用)"
echo "  2) Cloudflare DNS-01 API 验证 (不占用 80 端口，需提供 CF API Token)"
read -rp "请输入选项 [1 或 2, 默认: 1]: " CERT_MODE
CERT_MODE=${CERT_MODE:-1}

CF_TOKEN=""
if [ "$CERT_MODE" = "2" ]; then
    while true; do
        read -rp "请输入 Cloudflare API Token (需具备 Zone.DNS 编辑权限): " CF_TOKEN
        [ -n "$CF_TOKEN" ] && break
        echo -e "${YELLOW}Token 不能为空！${NC}"
    done
fi

echo -e "\n${GREEN}>>> 配置确认：${NC}"
echo -e "  伪装域名 : ${CYAN}${DOMAIN}${NC}"
echo -e "  回落地址 : ${CYAN}127.0.0.1:${LOCAL_PORT}${NC}"
echo -e "  证书模式 : ${CYAN}$([ "$CERT_MODE" = "2" ] && echo "Cloudflare DNS API" || echo "HTTP-01 (80端口)")${NC}"
read -rp "按回车键开始安装，或按 Ctrl+C 取消..."

echo -e "\n${GREEN}[1/5] 安装基础依赖与 Caddy Web 服务器...${NC}"
apt-get update -y
apt-get install -y curl wget tar socat cron debian-keyring debian-archive-keyring apt-transport-https

if ! command -v caddy >/dev/null 2>&1; then
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg --yes
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | tee /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -y
    apt-get install -y caddy
fi

echo -e "\n${GREEN}[2/5] 安装 acme.sh 并签发 SSL 证书...${NC}"
mkdir -p /etc/ssl/mycert /var/www/mirror/files
chmod 755 /etc/ssl/mycert

if [ ! -f "$HOME/.acme.sh/acme.sh" ]; then
    curl -s https://get.acme.sh | sh -s email="$EMAIL"
fi
ACME="$HOME/.acme.sh/acme.sh"
"$ACME" --set-default-ca --server letsencrypt

if [ "$CERT_MODE" = "2" ]; then
    export CF_Token="$CF_TOKEN"
    "$ACME" --issue --dns dns_cf -d "$DOMAIN"
else
    systemctl stop caddy || true
    "$ACME" --issue --standalone -d "$DOMAIN" --httpport 80
fi

"$ACME" --install-cert -d "$DOMAIN" \
    --key-file       /etc/ssl/mycert/privkey.key \
    --fullchain-file /etc/ssl/mycert/fullchain.cer \
    --reloadcmd      "chmod 644 /etc/ssl/mycert/privkey.key && systemctl reload caddy || systemctl start caddy || true"

chmod 644 /etc/ssl/mycert/fullchain.cer /etc/ssl/mycert/privkey.key

echo -e "\n${GREEN}[3/5] 生成开源镜像分发站前端页面...${NC}"
cat << 'EOF' > /var/www/mirror/index.html
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Edge OpenSource Tools &amp; Binaries Archive</title>
    <style>
        :root {
            --bg: #f8fafc; --card: #ffffff; --text: #0f172a;
            --muted: #64748b; --border: #e2e8f0; --primary: #2563eb;
            --primary-hover: #1d4ed8; --code-bg: #f1f5f9;
        }
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
            background: var(--bg); color: var(--text); line-height: 1.6; padding: 2rem 1rem;
        }
        .container { max-width: 1020px; margin: 0 auto; }
        header {
            border-bottom: 1px solid var(--border); padding-bottom: 1.5rem; margin-bottom: 1.5rem;
            display: flex; justify-content: space-between; align-items: flex-end; flex-wrap: wrap; gap: 1rem;
        }
        h1 { font-size: 1.5rem; font-weight: 700; letter-spacing: -0.025em; }
        .subtitle { color: var(--muted); font-size: 0.9rem; margin-top: 0.25rem; }
        .meta-bar { display: flex; gap: 0.75rem; align-items: center; flex-wrap: wrap; }
        .badge {
            font-size: 0.8rem; background: #dcfce7; color: #166534;
            padding: 0.25rem 0.75rem; border-radius: 9999px; font-weight: 500;
        }
        .dir-link {
            font-size: 0.85rem; color: var(--primary); text-decoration: none;
            border: 1px solid var(--border); background: var(--card);
            padding: 0.25rem 0.75rem; border-radius: 6px;
        }
        .dir-link:hover { border-color: var(--primary); }
        .toolbar { display: flex; gap: 0.6rem; margin-bottom: 1.25rem; flex-wrap: wrap; }
        .filter-btn {
            background: var(--card); border: 1px solid var(--border); padding: 0.4rem 0.9rem;
            border-radius: 6px; font-size: 0.85rem; cursor: pointer; color: var(--text);
        }
        .filter-btn:hover, .filter-btn.active { background: var(--primary); color: #fff; border-color: var(--primary); }
        .table-wrap {
            background: var(--card); border: 1px solid var(--border); border-radius: 8px;
            overflow-x: auto; box-shadow: 0 1px 2px rgba(0,0,0,0.04);
        }
        table { width: 100%; border-collapse: collapse; text-align: left; font-size: 0.9rem; }
        th, td { padding: 0.85rem 1rem; border-bottom: 1px solid var(--border); }
        th { background: #f8fafc; font-weight: 600; color: var(--muted); font-size: 0.78rem; text-transform: uppercase; }
        tr:last-child td { border-bottom: none; }
        tr:hover td { background: #f8fafc; }
        .pkg-name { font-weight: 600; color: var(--text); }
        .pkg-desc { font-size: 0.8rem; color: var(--muted); display: block; }
        .tag {
            display: inline-block; font-size: 0.75rem; padding: 0.15rem 0.5rem; border-radius: 4px;
            background: var(--code-bg); color: var(--muted); font-family: ui-monospace, Menlo, monospace;
        }
        .sha {
            font-family: ui-monospace, Menlo, monospace; font-size: 0.78rem;
            color: var(--muted); cursor: pointer;
        }
        .sha:hover { color: var(--primary); text-decoration: underline; }
        .dl-link { color: var(--primary); text-decoration: none; font-weight: 500; font-size: 0.85rem; }
        .dl-link:hover { color: var(--primary-hover); text-decoration: underline; }
        footer {
            margin-top: 2rem; text-align: center; font-size: 0.8rem; color: var(--muted);
            display: flex; justify-content: space-between; flex-wrap: wrap; gap: 0.5rem;
        }
    </style>
</head>
<body>
<div class="container">
    <header>
        <div>
            <h1>OpenSource Tools &amp; Binaries Archive</h1>
            <p class="subtitle">Static binary archive &amp; checksum verification mirror for Linux / macOS</p>
        </div>
        <div class="meta-bar">
            <span class="badge" id="sync-time">Sync Status: Active</span>
            <a href="/files/" class="dir-link">Browse /files/</a>
            <a href="/files/SHA256SUMS" class="dir-link">SHA256SUMS</a>
        </div>
    </header>

    <div class="toolbar">
        <button class="filter-btn active" onclick="filterPkg('all', this)">All Packages</button>
        <button class="filter-btn" onclick="filterPkg('network', this)">Networking</button>
        <button class="filter-btn" onclick="filterPkg('system', this)">System &amp; Monitoring</button>
        <button class="filter-btn" onclick="filterPkg('cli', this)">CLI Utilities</button>
    </div>

    <div class="table-wrap">
        <table>
            <thead>
                <tr>
                    <th>Package</th>
                    <th>Version</th>
                    <th>Arch</th>
                    <th>Size</th>
                    <th>SHA-256 (Click to Copy)</th>
                    <th>Download</th>
                </tr>
            </thead>
            <tbody id="pkg-list">
                <tr><td colspan="6" style="text-align:center;color:#64748b;">Loading package manifest...</td></tr>
            </tbody>
        </table>
    </div>

    <footer>
        <span>Upstream: GitHub Releases Official Binaries</span>
        <span>Protocol: HTTP/2 + TLS 1.3</span>
    </footer>
</div>

<script>
    async function loadManifest() {
        try {
            const res = await fetch('/files/manifest.json?t=' + Date.now());
            const data = await res.json();
            document.getElementById('sync-time').textContent = 'Last Sync: ' + data.updated_at;
            const tbody = document.getElementById('pkg-list');
            tbody.innerHTML = data.packages.map(p => `
                <tr data-cat="${p.category}">
                    <td><span class="pkg-name">${p.name}</span><span class="pkg-desc">${p.desc}</span></td>
                    <td><span class="tag">${p.version}</span></td>
                    <td>${p.arch}</td>
                    <td>${p.size}</td>
                    <td><span class="sha" title="${p.sha256}" onclick="copyHash('${p.sha256}')">${p.sha256.slice(0, 12)}...${p.sha256.slice(-6)}</span></td>
                    <td><a href="/files/${p.filename}" class="dl-link" download>Download</a></td>
                </tr>
            `).join('');
        } catch (e) {
            document.getElementById('pkg-list').innerHTML =
                '<tr><td colspan="6" style="text-align:center;color:#64748b;">Mirror directory active. Visit <a href="/files/">/files/</a> for raw archives.</td></tr>';
        }
    }

    function filterPkg(cat, btn) {
        document.querySelectorAll('.filter-btn').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
        document.querySelectorAll('#pkg-list tr').forEach(row => {
            row.style.display = (cat === 'all' || row.dataset.cat === cat) ? '' : 'none';
        });
    }

    function copyHash(hash) {
        navigator.clipboard.writeText(hash);
        alert('SHA-256 Copied:\n' + hash);
    }

    loadManifest();
</script>
</body>
</html>
EOF

echo -e "\n${GREEN}[4/5] 创建自动同步脚本并拉取首批开源包...${NC}"
cat << 'EOF' > /usr/local/bin/sync-mirror.sh
#!/usr/bin/env bash
set -e

MIRROR_DIR="/var/www/mirror/files"
TEMP_DIR="/tmp/mirror_sync_$$"
mkdir -p "$MIRROR_DIR" "$TEMP_DIR"
trap 'rm -rf "$TEMP_DIR"' EXIT

PACKAGES=(
  "jqlang/jq|jq-linux-amd64$|jq-linux-amd64|jq-static|cli|linux-amd64|Command-line JSON processor"
  "BurntSushi/ripgrep|x86_64-unknown-linux-musl\.tar\.gz$|ripgrep-linux-amd64.tar.gz|ripgrep|cli|linux-amd64|Fast recursive line-oriented search tool"
  "sharkdp/fd|x86_64-unknown-linux-musl\.tar\.gz$|fd-linux-amd64.tar.gz|fd-find|cli|linux-amd64|Simple, fast user-friendly alternative to find"
  "prometheus/node_exporter|linux-amd64\.tar\.gz$|node_exporter-linux-amd64.tar.gz|node_exporter|system|linux-amd64|Prometheus exporter for hardware and OS metrics"
  "caddyserver/caddy|linux_amd64\.tar\.gz$|caddy-linux-amd64.tar.gz|caddy-server|network|linux-amd64|Fast, multi-platform web server with automatic HTTPS"
)

JSON_ITEMS=()

for item in "${PACKAGES[@]}"; do
    IFS='|' read -r repo pattern filename name cat arch desc <<< "$item"
    api_json=$(curl -sL "https://api.github.com/repos/${repo}/releases/latest")
    tag=$(echo "$api_json" | grep -oE '"tag_name": *"[^"]+"' | cut -d'"' -f4 | head -n 1)
    url=$(echo "$api_json" | grep -oE '"browser_download_url": *"[^"]+"' | cut -d'"' -f4 | grep -E "$pattern" | head -n 1)

    if [ -n "$url" ]; then
        curl -sL --retry 3 --connect-timeout 15 -o "${TEMP_DIR}/${filename}" "$url"
        if [ "$(stat -c%s "${TEMP_DIR}/${filename}")" -gt 102400 ]; then
            mv -f "${TEMP_DIR}/${filename}" "${MIRROR_DIR}/${filename}"
        fi
    fi

    if [ -f "${MIRROR_DIR}/${filename}" ]; then
        sha=$(sha256sum "${MIRROR_DIR}/${filename}" | awk '{print $1}')
        size=$(du -h "${MIRROR_DIR}/${filename}" | awk '{print $1}')
        ver="${tag:-latest}"
        JSON_ITEMS+=("{\"name\":\"$name\",\"version\":\"$ver\",\"category\":\"$cat\",\"arch\":\"$arch\",\"size\":\"$size\",\"sha256\":\"$sha\",\"filename\":\"$filename\",\"desc\":\"$desc\"}")
    fi
done

cd "$MIRROR_DIR"
sha256sum *.tar.gz jq-* 2>/dev/null > SHA256SUMS || true

UPDATED_AT=$(date -u '+%Y-%m-%d %H:%M UTC')
IFS=','
cat << JSON > "${MIRROR_DIR}/manifest.json"
{
  "updated_at": "${UPDATED_AT}",
  "packages": [${JSON_ITEMS[*]}]
}
JSON
EOF

chmod +x /usr/local/bin/sync-mirror.sh
/usr/local/bin/sync-mirror.sh

echo -e "\n${GREEN}[5/5] 配置 Caddy Web 服务与每周自动更新定时任务...${NC}"
cat << EOF > /etc/caddy/Caddyfile
{
    auto_https off
}

https://${DOMAIN}:${LOCAL_PORT} {
    bind 127.0.0.1
    tls /etc/ssl/mycert/fullchain.cer /etc/ssl/mycert/privkey.key
    root * /var/www/mirror

    file_server /files/* {
        browse
    }
    file_server
}
EOF

systemctl enable caddy
systemctl restart caddy

(crontab -l 2>/dev/null | grep -v "sync-mirror.sh"; echo "15 3 * * 0 /usr/local/bin/sync-mirror.sh >> /var/log/mirror-sync.log 2>&1") | crontab -

echo -e "\n${CYAN}======================================================${NC}"
echo -e "${GREEN}   部署全部完成！请按以下参数对接你的节点服务端：   ${NC}"
echo -e "${CYAN}======================================================${NC}"
echo -e "  Reality 目标地址 (Dest)       : ${YELLOW}127.0.0.1:${LOCAL_PORT}${NC}"
echo -e "  Reality 伪装域名 (ServerNames): ${YELLOW}${DOMAIN}${NC}"
echo -e "  本地校验命令                  : ${CYAN}curl -I --tlsv1.3 --http2 --resolve ${DOMAIN}:${LOCAL_PORT}:127.0.0.1 https://${DOMAIN}:${LOCAL_PORT}${NC}"
echo -e "${CYAN}======================================================${NC}"
