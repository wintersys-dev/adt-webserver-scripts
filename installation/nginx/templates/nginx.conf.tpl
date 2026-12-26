user __NGINX_USER__;
worker_processes __CPU_WORKERS__;
worker_rlimit_nofile __WORKER_RLIMIT_NOFILE__;
pid /run/nginx.pid;

events {
    worker_connections __WORKER_CONNECTIONS__;
    multi_accept on;
    use epoll;
}

http {
    include __CONFIGDIR__/mime.types;
    default_type application/octet-stream;

    # Logging
    log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                    '$status $body_bytes_sent "$http_referer" '
                    '"$http_user_agent" "$http_x_forwarded_for"';
    access_log __LOGDIR__/access.log main buffer=32k flush=5s;
    error_log __LOGDIR__/error.log warn;

    # Core Performance & Socket Tuning
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    keepalive_requests 1000;
    types_hash_max_size 2048;
    server_tokens off;
    client_max_body_size 64m;

    # Open File Descriptor & Metadata Cache (RAM-scaled)
    open_file_cache max=__OPEN_FILE_CACHE_MAX__ inactive=30s;
    open_file_cache_valid 60s;
    open_file_cache_min_uses 2;
    open_file_cache_errors on;

    # FastCGI Buffer Tuning (RAM-scaled)
    fastcgi_buffer_size 32k;
    fastcgi_buffers __FASTCGI_BUFFERS__;
    fastcgi_busy_buffers_size 64k;
    fastcgi_temp_file_write_size 64k;

    # Compression
    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_min_length 256;
    gzip_types
        text/plain
        text/css
        text/xml
        text/javascript
        application/json
        application/javascript
        application/xml
        application/xml+rss
        application/xhtml+xml
        application/wasm
        image/svg+xml
        font/woff2;

    # Virtual Hosts
    include __CONFIGDIR__/conf.d/*.conf;
}

