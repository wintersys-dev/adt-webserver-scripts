<VirtualHost *:443>
    ServerName __PRIMARY_SERVER_NAME__
    __SERVER_ALIAS_LINE__
    DocumentRoot "__WEBROOT__"

    SSLEngine on
    SSLCertificateFile      "__SSL_CERT__"
    SSLCertificateKeyFile   "__SSL_KEY__"

    Include __CONFIGDIR__/snippets/ssl-hardened.conf
    Include __CONFIGDIR__/snippets/app-routes.conf

    Redirect 200 /apache-health
</VirtualHost>
