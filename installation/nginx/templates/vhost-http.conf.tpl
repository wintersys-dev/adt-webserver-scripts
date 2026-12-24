server {
    listen __LISTEN_DIRECTIVE__;
    server_name __SERVER_NAME__;
    root __WEBROOT__;
    include __CONFIGDIR__/snippets/app-routes.conf;
    location = /nginx-health { access_log off; return 200 "OK\n"; }
}
