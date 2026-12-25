Define APACHE_RUN_DIR /run/apache2
Define APACHE_LOG_DIR __LOGDIR__
ServerRoot "__CONFIGDIR__"
ServerName __PRIMARY_SERVER_NAME__
PidFile /run/apache2/apache2.pid
Timeout 60
KeepAlive On
MaxKeepAliveRequests 100
KeepAliveTimeout 5

User __APACHE_USER__
Group __APACHE_USER__

HostnameLookups Off
ErrorLog "__LOGDIR__/error.log"
LogLevel warn

IncludeOptional __CONFIGDIR__/mods-enabled/*.load
IncludeOptional __CONFIGDIR__/mods-enabled/*.conf

LogFormat "%h %l %u %t \"%r\" %>s %b \"%{Referer}i\" \"%{User-Agent}i\"" combined
CustomLog "__LOGDIR__/access.log" combined

ServerTokens Prod
ServerSignature Off
TraceEnable Off

__LISTEN_DIRECTIVE__
<IfModule ssl_module>
    __SSL_LISTEN_DIRECTIVE__
</IfModule>

<Directory />
    Options FollowSymLinks
    AllowOverride None
    Require all denied
</Directory>

<Directory "__WEBROOT__">
    Options -Indexes +FollowSymLinks
    AllowOverride All
    Require all granted
</Directory>

DirectoryIndex index.php index.html

<FilesMatch "^\.ht">
    Require all denied
</FilesMatch>

IncludeOptional __CONFIGDIR__/conf-enabled/*.conf
IncludeOptional __CONFIGDIR__/sites-enabled/*.conf

