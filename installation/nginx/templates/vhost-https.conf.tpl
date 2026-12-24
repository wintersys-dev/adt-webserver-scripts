server {
    listen __SSL_TCP_LISTEN__;
    listen __SSL_UDP_LISTEN__;
    http2 on;
    server_name __SERVER_NAME__;
    root __WEBROOT__;
    ssl_certificate     __SSL_CERT__;
    ssl_certificate_key __SSL_KEY__;
    include __CONFIGDIR__/snippets/ssl-quic-hardened.conf;
    if ($ssl_early_data = "1") { set $early_unsafe "${request_method}"; }
    if ($early_unsafe ~* "^(POST|PUT|DELETE|PATCH)$") { return 425; }
    include __CONFIGDIR__/snippets/app-routes.conf;
    location = /nginx-health { access_log off; return 200 "OK\n"; }
}
