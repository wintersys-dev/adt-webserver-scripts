<VirtualHost *:80>
    ServerName __PRIMARY_SERVER_NAME__
    __SERVER_ALIAS_LINE__
    DocumentRoot "__WEBROOT__"

    Include __CONFIGDIR__/snippets/app-routes.conf

    Redirect 200 /apache-health
</VirtualHost>

