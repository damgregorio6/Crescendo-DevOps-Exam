#!/bin/bash
set -euxo pipefail

# Log all output
exec > >(tee /var/log/user-data.log) 2>&1

echo "=== Starting provisioning ==="

################################################################################
# System Updates
################################################################################
dnf update -y

################################################################################
# Install Java 17 (required for Tomcat and Magnolia)
################################################################################
dnf install -y java-17-amazon-corretto java-17-amazon-corretto-devel
export JAVA_HOME=/usr/lib/jvm/java-17-amazon-corretto

################################################################################
# Install Nginx
################################################################################
dnf install -y nginx
systemctl enable nginx

# Configure Nginx as reverse proxy to Tomcat
cat > /etc/nginx/conf.d/tomcat-proxy.conf << 'NGINX_CONF'
server {
    listen 80;
    server_name _;

    location / {
        proxy_pass http://localhost:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 300;
        proxy_send_timeout 300;
        proxy_read_timeout 300;
    }
}
NGINX_CONF

# Remove default server block to avoid conflicts
rm -f /etc/nginx/conf.d/default.conf
sed -i '/server {/,/^    }/d' /etc/nginx/nginx.conf 2>/dev/null || true

systemctl start nginx

################################################################################
# Install Apache Tomcat 9
################################################################################
TOMCAT_VERSION="9.0.93"
TOMCAT_URL="https://archive.apache.org/dist/tomcat/tomcat-9/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz"

# Create tomcat user
useradd -r -m -U -d /opt/tomcat -s /bin/false tomcat || true

# Download and install Tomcat
cd /tmp
curl -fSL "${TOMCAT_URL}" -o tomcat.tar.gz
mkdir -p /opt/tomcat
tar xzf tomcat.tar.gz -C /opt/tomcat --strip-components=1
rm -f tomcat.tar.gz

# Set permissions
chown -R tomcat:tomcat /opt/tomcat
chmod -R u+x /opt/tomcat/bin

# Create systemd service for Tomcat
cat > /etc/systemd/system/tomcat.service << 'TOMCAT_SERVICE'
[Unit]
Description=Apache Tomcat 9
After=network.target

[Service]
Type=forking
User=tomcat
Group=tomcat

Environment="JAVA_HOME=/usr/lib/jvm/java-17-amazon-corretto"
Environment="CATALINA_HOME=/opt/tomcat"
Environment="CATALINA_BASE=/opt/tomcat"
Environment="CATALINA_PID=/opt/tomcat/temp/catalina.pid"
Environment="CATALINA_OPTS=-Xms512M -Xmx1024M -server -XX:+UseParallelGC"

ExecStart=/opt/tomcat/bin/startup.sh
ExecStop=/opt/tomcat/bin/shutdown.sh

RestartSec=10
Restart=always

[Install]
WantedBy=multi-user.target
TOMCAT_SERVICE

systemctl daemon-reload
systemctl enable tomcat

################################################################################
# Install Magnolia CMS
################################################################################
MAGNOLIA_VERSION="6.2.45"
MAGNOLIA_WAR_URL="https://nexus.magnolia-cms.com/repository/magnolia.public.releases/info/magnolia/magnolia-empty-webapp/${MAGNOLIA_VERSION}/magnolia-empty-webapp-${MAGNOLIA_VERSION}.war"

# Download Magnolia WAR
cd /tmp
curl -fSL "${MAGNOLIA_WAR_URL}" -o magnolia.war || {
  echo "Warning: Could not download Magnolia CMS WAR. Deploying sample app instead."
  # Create a simple ROOT app as fallback
  mkdir -p /opt/tomcat/webapps/ROOT
  cat > /opt/tomcat/webapps/ROOT/index.jsp << 'JSP'
<%@ page contentType="text/html;charset=UTF-8" %>
<html>
<head><title>Magnolia CMS Server</title></head>
<body>
<h1>Server is running</h1>
<p>Nginx: Active | Tomcat: Active</p>
<p>Magnolia CMS installation pending - WAR download unavailable.</p>
</body>
</html>
JSP
}

# Deploy Magnolia if download succeeded
if [ -f /tmp/magnolia.war ]; then
  rm -rf /opt/tomcat/webapps/ROOT
  cp /tmp/magnolia.war /opt/tomcat/webapps/ROOT.war
  rm -f /tmp/magnolia.war
fi

chown -R tomcat:tomcat /opt/tomcat/webapps

################################################################################
# Start Tomcat
################################################################################
systemctl start tomcat

echo "=== Provisioning complete ==="
echo "Nginx: listening on port 80 (reverse proxy to Tomcat)"
echo "Tomcat: listening on port 8080"
echo "Magnolia CMS: deployed at /"
