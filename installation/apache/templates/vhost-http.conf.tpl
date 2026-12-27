<VirtualHost *:__LISTEN_DIRECTIVE__>
    ServerName __PRIMARY_SERVER_NAME__
__SERVER_ALIAS_LINE__
    DocumentRoot "__WEBROOT__"

    <Directory "__WEBROOT__">
        Options -Indexes +FollowSymLinks
        DirectoryIndex index.php index.html index.htm
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog __LOGDIR__/error.log
    CustomLog __LOGDIR__/access.log combined

    Include __CONFIGDIR__/snippets/app-routes.conf
</VirtualHost>


