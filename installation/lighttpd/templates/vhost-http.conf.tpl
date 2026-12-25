$HTTP["host"] __HOST_CONDITION__ {
    server.document-root = "__WEBROOT__"
    include "__CONFIGDIR__/snippets/app-routes.conf"
}
