ServerRoot "__CONFIGDIR__"
ServerName localhost
PidFile /run/apache2/apache2.pid
Mutex file:/run/apache2 default

User __APACHE_USER__
Group __APACHE_USER__

Timeout 60
KeepAlive On
MaxKeepAliveRequests 1000
KeepAliveTimeout 5
HostnameLookups Off
ServerTokens Prod
ServerSignature Off
TraceEnable Off

# Modules (driver-specific: nala mods-enabled or source modules.load)
Include __CONFIGDIR__/snippets/modules.conf

# Listening Ports (Single Source of Truth)
Listen __LISTEN_DIRECTIVE__
<IfModule mod_ssl.c>
    Listen __SSL_LISTEN_DIRECTIVE__
</IfModule>

# Event MPM Process & Thread Tuning (RAM + vCPU auto-scaled)
<IfModule mpm_event_module>
    ServerLimit             __SERVER_LIMIT__
    StartServers            __START_SERVERS__
    MinSpareThreads         __MIN_SPARE_THREADS__
    MaxSpareThreads         __MAX_SPARE_THREADS__
    ThreadLimit             64
    ThreadsPerChild         __THREADS_PER_CHILD__
    MaxRequestWorkers       __MAX_WORKERS__
    MaxConnectionsPerChild  10000
</IfModule>

# Logging
ErrorLog __LOGDIR__/error.log
LogLevel warn
LogFormat "%h %l %u %t \"%r\" %>s %b \"%{Referer}i\" \"%{User-Agent}i\"" combined
CustomLog __LOGDIR__/access.log combined

# Security Headers
<IfModule mod_headers.c>
    Header always set X-Frame-Options "SAMEORIGIN"
    Header always set X-Content-Type-Options "nosniff"
    Header always set Referrer-Policy "strict-origin-when-cross-origin"
    Header always unset X-Powered-By
</IfModule>

# Compression
<IfModule mod_deflate.c>
    AddOutputFilterByType DEFLATE text/plain text/html text/xml text/css text/javascript application/javascript application/json application/xml application/rss+xml image/svg+xml font/woff2
</IfModule>

# Base Filesystem Lockout
<Directory />
    Options None
    AllowOverride None
    Require all denied
</Directory>

AccessFileName .htaccess
<FilesMatch "^\.ht">
    Require all denied
</FilesMatch>

# Virtual Hosts
IncludeOptional __CONFIGDIR__/sites-enabled/*.conf


IncludeOptional __CONFIGDIR__/conf-enabled/*.conf
IncludeOptional __CONFIGDIR__/sites-enabled/*.conf

