<VirtualHost *:80>
    ServerName __PRIMARY_SERVER_NAME__
    __SERVER_ALIAS_LINE__
    DocumentRoot "__WEBROOT__"

    Include __CONFIGDIR__/snippets/app-routes.conf

    <Location "/apache-health">
        SetHandler none
        Require all granted
    </Location>
    Alias "/apache-health" "/dev/null"
    ErrorDocument 404 "OK\n"
</VirtualHost>
