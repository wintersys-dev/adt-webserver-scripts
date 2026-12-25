$SERVER["socket"] == ":443" {
    ssl.engine  = "enable"
    ssl.pemfile = "__SSL_CERT__"
    ssl.privkey = "__SSL_KEY__"
    include "__CONFIGDIR__/snippets/ssl-hardened.conf"
}

$HTTP["host"] __HOST_CONDITION__ {
    server.document-root = "__WEBROOT__"
    include "__CONFIGDIR__/snippets/app-routes.conf"
}
