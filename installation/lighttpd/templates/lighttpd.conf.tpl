server.modules = (
    "mod_indexfile",
    "mod_access",
    "mod_alias",
    "mod_redirect",
    "mod_rewrite",
    "mod_setenv",
    "mod_fastcgi",
    "mod_openssl",
    "mod_accesslog",
    "mod_dirlisting",
    "mod_staticfile"
)

server.document-root        = "__WEBROOT__"
server.upload-dirs          = ( "/var/cache/lighttpd/uploads" )
server.errorlog             = "__LOGDIR__/error.log"
accesslog.filename          = "__LOGDIR__/access.log"
server.pid-file             = "/var/run/lighttpd/lighttpd.pid"
server.username             = "__LIGHTTPD_USER__"
server.groupname            = "__LIGHTTPD_USER__"
server.tag                  = "lighttpd"
server.max-keep-alive-requests = 100
server.max-keep-alive-idle  = 5

__BIND_DIRECTIVE__

index-file.names            = ( "index.php", "index.html" )
dir-listing.activate        = "disable"
url.access-deny             = ( "~", ".inc", ".ht", ".git", ".env" )
static-file.exclude-extensions = ( ".php", ".pl", ".fcgi" )

mimetype.assign = (
    ".html" => "text/html; charset=utf-8",
    ".htm"  => "text/html; charset=utf-8",
    ".css"  => "text/css; charset=utf-8",
    ".js"   => "application/javascript; charset=utf-8",
    ".json" => "application/json",
    ".xml"  => "application/xml",
    ".svg"  => "image/svg+xml",
    ".png"  => "image/png",
    ".jpg"  => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".webp" => "image/webp",
    ".gif"  => "image/gif",
    ".ico"  => "image/x-icon",
    ".woff2"=> "font/woff2",
    ".woff" => "font/woff",
    ".ttf"  => "font/ttf",
    ".txt"  => "text/plain; charset=utf-8"
)

include "__CONFIGDIR__/conf-enabled/*.conf"
