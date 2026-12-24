# Wintersys Agile Deployment Toolkit — Installation Cheat Sheet

## Directory Layout
- `InstallWebserver.sh` / `PurgeWebserver.sh` — Top-level web server dispatchers
- `DeployApplication.sh` — Top-level CMS/LMS application dispatcher
- `nginx/` — `InstallNginx.sh`, `UpgradeNginx.sh`, `PurgeNginx.sh`, `drivers/`, `apps/`
- `apache/` — `InstallApache.sh`, `PurgeApache.sh`, `drivers/`, `apps/`
- `lighttpd/` — `InstallLighttpd.sh`, `PurgeLighttpd.sh`, `drivers/`, `apps/`
- `applications/` — `DeployJoomla.sh`, `DeployWordPress.sh`, `DeployDrupal.sh`, `DeployMoodle.sh`

---

## 1. NGINX & freenginx (`nginx/InstallNginx.sh`)
Supported `--app` values: `static`, `joomla`, `wordpress`, `drupal`, `drupal-cms`, `moodle`

### Install NGINX Mainline via Nala (APT)
./nginx/InstallNginx.sh --flavour nginx --driver nala --branch mainline \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem

### Compile NGINX from Source (with Brotli, Headers-More, HTTP/3)
./nginx/InstallNginx.sh --flavour nginx --driver source --version 1.31.11 \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem

### Compile freenginx from Source (requires explicit `--driver source`)
./nginx/InstallNginx.sh --flavour freenginx --driver source --version 1.31.7 \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem

### Zero-Downtime Binary Upgrade (Source Builds)
./nginx/UpgradeNginx.sh --flavour freenginx --version 1.31.8

---

## 2. Apache HTTP Server (`apache/InstallApache.sh`)

### Install Apache via Nala (`event` MPM + `proxy_fcgi` + TLS 1.3)
./apache/InstallApache.sh --driver nala \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem

### Compile Apache from Source
./apache/InstallApache.sh --driver source --version 2.4.63 \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem

---

## 3. Lighttpd (`lighttpd/InstallLighttpd.sh`)

### Install Lighttpd via Nala (`mod_fastcgi` + TLS 1.3)
./lighttpd/InstallLighttpd.sh --driver nala \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem

### Compile Lighttpd from Source
./lighttpd/InstallLighttpd.sh --driver source --version 1.4.77 \
  --app joomla --webroot /var/www/html/joomla \
  --server-name "https://example.com example.com" \
  --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem
---

## 4. Application Deployers (`applications/Deploy*.sh`)

### Joomla (`applications/DeployJoomla.sh`)
./applications/DeployJoomla.sh \
  --version 5.2.3 --webroot /var/www/html/joomla \
  --site-name "My Joomla Site" \
  --admin-username "admin" --admin-password "StrongAdminPassword!" --admin-email "admin@example.com" \
  --db-name "joomla_db" --db-user "joomla_user" --db-pass "StrongDbPassword!"

### WordPress (`applications/DeployWordPress.sh`)
./applications/DeployWordPress.sh \
  --version latest --url "https://example.com" --webroot /var/www/html/wordpress \
  --site-title "My WordPress Site" \
  --admin-user "admin" --admin-password "StrongAdminPassword!" --admin-email "admin@example.com" \
  --db-name "wp_db" --db-user "wp_user" --db-pass "StrongDbPassword!"

### Drupal & Drupal CMS (`applications/DeployDrupal.sh`)
./applications/DeployDrupal.sh \
  --flavour drupal-cms --webroot /var/www/html/drupal-cms \
  --site-name "My Drupal Site" \
  --admin-user "admin" --admin-password "StrongAdminPassword!" --admin-email "admin@example.com" \
  --db-name "drupal_db" --db-user "drupal_user" --db-pass "StrongDbPassword!"

### Moodle (`applications/DeployMoodle.sh`)
./applications/DeployMoodle.sh \
  --branch 405 --version 4.5.1 --url "https://example.com" \
  --webroot /var/www/html/moodle --dataroot /var/moodledata \
  --full-name "My Academy" --short-name "Academy" \
  --admin-user "admin" --admin-password "StrongAdminPassword!" --admin-email "admin@example.com" \
  --db-name "moodle_db" --db-user "moodle_user" --db-pass "StrongDbPassword!"

---

## 5. Cleanup & Switching Webservers (`PurgeWebserver.sh`)
- Purge all webservers (preserve `/var/www/html`): `./PurgeWebserver.sh`
- Purge a specific webserver: `./PurgeWebserver.sh --webserver nginx`
- Purge everything including `/var/www/html`: `./PurgeWebserver.sh --remove-data`
