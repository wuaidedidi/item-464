#!/usr/bin/env bash
set -euo pipefail

export TZ="${TZ:-Asia/Shanghai}"
export DB_HOST="${DB_HOST:-127.0.0.1}"
export DB_USER="${DB_USER:-root}"
export DB_PASSWORD="${DB_PASSWORD:-root}"

mkdir -p /run/mysqld /app/uploads
chown -R mysql:mysql /run/mysqld /var/lib/mysql /app/uploads

echo "[pms] starting MySQL on port 3306"
gosu mysql mysqld --bind-address=0.0.0.0 --character-set-server=utf8mb4 --collation-server=utf8mb4_unicode_ci &
MYSQL_PID=$!

for i in $(seq 1 60); do
  if mysqladmin ping --protocol=socket -uroot --silent >/dev/null 2>&1 || mysqladmin ping -h127.0.0.1 -uroot -proot --silent >/dev/null 2>&1; then
    break
  fi
  if ! kill -0 "$MYSQL_PID" >/dev/null 2>&1; then
    echo "[pms] MySQL stopped before it became ready"
    exit 1
  fi
  sleep 1
done

if [ ! -f /var/lib/mysql/.pms_initialized ]; then
  echo "[pms] initializing database pms"
  mysql --protocol=socket -uroot <<SQL
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY 'root';
CREATE USER IF NOT EXISTS 'root'@'%' IDENTIFIED WITH mysql_native_password BY 'root';
ALTER USER 'root'@'%' IDENTIFIED WITH mysql_native_password BY 'root';
GRANT ALL PRIVILEGES ON *.* TO 'root'@'%' WITH GRANT OPTION;
FLUSH PRIVILEGES;
SQL
  mysql -h127.0.0.1 -uroot -proot < /app/database/init.sql
  touch /var/lib/mysql/.pms_initialized
fi

echo "[pms] starting Spring Boot backend on port 8080"
java -jar /app/backend/app.jar &
BACKEND_PID=$!

for i in $(seq 1 90); do
  if curl -fsS http://127.0.0.1:8080/actuator/health >/dev/null 2>&1; then
    echo "[pms] backend health check passed at http://localhost:8080/actuator/health"
    break
  fi
  if ! kill -0 "$BACKEND_PID" >/dev/null 2>&1; then
    echo "[pms] backend stopped before it became healthy"
    exit 1
  fi
  sleep 1
done

echo "[pms] starting Nginx frontend on port 80"
echo "[pms] frontend ready at http://localhost:80"

trap 'kill "$BACKEND_PID" "$MYSQL_PID" >/dev/null 2>&1 || true' EXIT
nginx -g 'daemon off;'
