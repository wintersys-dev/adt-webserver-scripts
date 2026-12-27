Listen __LISTEN_DIRECTIVE__

<IfModule mod_ssl.c>
    Listen __SSL_LISTEN_DIRECTIVE__
</IfModule>

<VirtualHost *:__LISTEN_DIRECTIVE__>
    ServerName __PRIMARY_SERVER_NAME__
__SERVER_ALIAS_LINE__
    RewriteEngine On
    RewriteRule ^ https://%{HTTP_HOST}%{REQUEST_URI} [L,NE,R=301]
</VirtualHost>

<IfModule mod_ssl.c>
<VirtualHost *:__SSL_LISTEN_DIRECTIVE__>
    ServerName __PRIMARY_SERVER_NAME__
__SERVER_ALIAS_LINE__
    DocumentRoot "__WEBROOT__"

    Protocols h2 http/1.1
    SSLEngine on
    SSLCertificateFile "__SSL_CERT__"
    SSLCertificateKeyFile "__SSL_KEY__"
    Include __CONFIGDIR__/snippets/ssl-hardened.conf

    ErrorLog __LOGDIR__/error.log
    CustomLog __LOGDIR__/access.log combined

    Include __CONFIGDIR__/snippets/app-routes.conf
</VirtualHost>
</IfModule>

