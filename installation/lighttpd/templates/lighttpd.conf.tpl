server.modules = (
    "mod_indexfile",
    "mod_access",
    "mod_alias",
    "mod_redirect",
    "mod_rewrite",
    "mod_setenv",
    "mod_fastcgi",
    "mod_deflate",
    "mod_expire",
    "mod_accesslog",
    "mod_dirlisting",
    "mod_staticfile"
)

server.document-root        = "__WEBROOT__"
server.upload-dirs          = ( "/var/cache/lighttpd/uploads" )
server.errorlog             = "__LOGDIR__/error.log"
accesslog.filename          = "__LOGDIR__/access.log"
server.pid-file             = "/run/lighttpd/lighttpd.pid"
server.username             = "__LIGHTTPD_USER__"
server.groupname            = "__LIGHTTPD_USER__"
server.port                 = __PORT__
__BIND_LINE__
__SERVER_NAME_LINE__

# Event Loop & Concurrency (RAM + vCPU auto-scaled)
server.event-handler        = "epoll"
server.network-backend      = "sendfile"
server.max-fds              = __LIGHTTPD_MAX_FDS__
server.max-connections      = __LIGHTTPD_MAX_CONNECTIONS__
server.max-worker           = __LIGHTTPD_MAX_WORKERS__
server.max-keep-alive-requests = 1000
server.max-keep-alive-idle  = 15
server.max-read-idle        = 60
server.max-write-idle       = 120
server.max-request-size     = 65536
server.tag                  = "lighttpd"

index-file.names            = ( "index.php", "index.html", "index.htm" )
url.access-deny             = ( "~", ".inc", ".git", ".env", ".htaccess", ".htpasswd" )
static-file.exclude-extensions = ( ".php", ".pl", ".fcgi" )

# MIME Types
include_shell "/usr/share/lighttpd/create-mime.conf.pl"

# Security Headers
setenv.add-response-header = (
    "X-Frame-Options"        => "SAMEORIGIN",
    "X-Content-Type-Options" => "nosniff",
    "Referrer-Policy"        => "strict-origin-when-cross-origin"
)

# Compression
deflate.cache-dir           = "/var/cache/lighttpd/compress"
deflate.mimetypes           = (
    "text/plain",
    "text/html",
    "text/css",
    "text/xml",
    "text/javascript",
    "application/javascript",
    "application/json",
    "application/xml",
    "application/rss+xml",
    "image/svg+xml",
    "font/woff2"
)

# Virtual Hosts
include "__CONFIGDIR__/conf-enabled/*.conf"



