# 1. Install NGINX Mainline via Nala (HTTP only)
./InstallNginx.sh --flavor nginx --driver nala --branch mainline

# 2. Compile freenginx 1.31.7 with Brotli, Headers-More, TLS 1.3 & HTTP/3 QUIC
##./InstallNginx.sh --flavor freenginx --version 1.31.7 \
 # --server-name example.com \
 # --ssl-cert /etc/letsencrypt/live/https://example.com \
 # --ssl-key /etc/letsencrypt/live/https://example.com

# 3. Cleanly purge before switching flavors/drivers
#./PurgeNginx.sh
