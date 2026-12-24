user __NGINX_USER__;
worker_processes __CPU_WORKERS__;
pid /run/nginx.pid;
error_log __LOGDIR__/error.log warn;

events {
    worker_connections 2048;
    multi_accept on;
    use epoll;
}

http {
    include       __CONFIGDIR__/mime.types;
    default_type  application/octet-stream;
    log_format main '$remote_addr - $remote_user [$time_local] "$request" $status $body_bytes_sent "$http_referer" "$http_user_agent"';
    access_log __LOGDIR__/access.log main;
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    server_tokens off;
__HEADERS_CLEAR_BLOCK__
    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_types text/plain text/css text/xml application/json application/javascript application/xml+rss application/atom+xml image/svg+xml;
__BROTLI_BLOCK__
    include __CONFIGDIR__/conf.d/*.conf;
}
