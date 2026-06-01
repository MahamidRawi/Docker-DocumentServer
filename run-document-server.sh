#!/bin/bash
set -o pipefail
umask 0022 # Ensure created files get 644 and dirs 755 regardless of container defaults.
# shellcheck source=run-document-server-libs.sh
source "$(dirname "$0")/run-document-server-libs.sh" # Load shared helper functions.
trap clean_exit SIGTERM SIGQUIT SIGABRT SIGINT # Graceful shutdown on any termination signal.

# Initialize variables, SSL certificates, and filesystem layout.
init_config
init_ssl
init_folders

# Configure services: apply settings locally or wait for remote data container.
if [ "${ONLYOFFICE_DATA_CONTAINER_HOST}" = "localhost" ]; then
  read_setting
  update_welcome_page
  update_ds_settings
  [ "${DB_AVAILABLE}" = "true" ]       && setup_db
  [ "${RABBITMQ_AVAILABLE}" = "true" ] && setup_rabbitmq
  [ "${REDIS_AVAILABLE}" = "true" ]    && setup_redis
  [ "${METRICS_ENABLED}" = "true" ]    && update_statsd_settings
else
  waiting_for_connection "${ONLYOFFICE_DATA_CONTAINER_HOST}" "${ONLYOFFICE_DATA_CONTAINER_PORT}"
  read_setting
  update_welcome_page
fi

# Start bundled local services (postgresql, rabbitmq, redis if running in-container).
for SVC in "${LOCAL_SERVICES[@]}"; do service "$SVC" start; done

# Create PostgreSQL database and schema if this is a new or missing database.
[ "${DB_AVAILABLE}" = "true" ] && init_postgresql_db

# Full startup: only runs in non-data-container mode.
if [ "${ONLYOFFICE_DATA_CONTAINER}" != "true" ]; then
  # Start plugin manager in background before waiting for services.
  if [ "${PLUGINS_ENABLED}" = "true" ]; then
    ( documentserver-pluginsmanager.sh -r false --update="${APP_DIR}/sdkjs-plugins/plugin-list-default.json" >/dev/null; echo "[pluginsmanager] Plugins initialization finished" >/proc/1/fd/1 ) &
  fi

  # Wait for external services to become ready.
  [ "${DB_AVAILABLE}" = "true" ]       && { waiting_for_db; [ "${IS_UPGRADE}" = "true" ] && run_db_tbl upgrade; }
  [ "${RABBITMQ_AVAILABLE}" = "true" ] && waiting_for_connection "${AMQP_SERVER_HOST}" "${AMQP_SERVER_PORT}"
  [ "${REDIS_AVAILABLE}" = "true" ]    && waiting_for_connection "${REDIS_SERVER_HOST}" "${REDIS_SERVER_PORT}"
  [ "${IS_UPGRADE}" = "true" ]       && update_release_date

  # Apply nginx configuration (SSL, workers, access log, securelink).
  update_nginx_settings

  # Enable optional supervisor services and start supervisor and cron.
  configure_autostart
  ${ADMINPANEL_AVAILABLE} && tail -n 0 -F "$DS_LOG_DIR/adminpanel/out.log" &
  service supervisor start
  update_logrotate_settings
  service cron start
fi

# nginx runs in all modes: as a proxy and as a data-container health endpoint.
start_process documentserver-flush-cache.sh -r false
service nginx start

# Obtain or renew Let's Encrypt certificate if domain is configured.
if [[ -n "${LETS_ENCRYPT_DOMAIN}" && -n "${LETS_ENCRYPT_MAIL}" ]]; then
  if [[ ! -f "${SSL_CERTIFICATE_PATH}" && ! -f "${SSL_KEY_PATH}" ]]; then
    start_process documentserver-letsencrypt.sh "${LETS_ENCRYPT_MAIL}" "${LETS_ENCRYPT_DOMAIN}"
  fi
fi

# Background tasks: font generation, static gzip, log tailing.
[ "${GENERATE_FONTS}" == "true" ] && start_process documentserver-generate-allfonts.sh "${ONLYOFFICE_DATA_CONTAINER}"
start_process documentserver-static-gzip.sh "${ONLYOFFICE_DATA_CONTAINER}"

echo "${JWT_MESSAGE}"

start_process bash -c "find '$DS_LOG_DIR' '$DS_LOG_DIR-example' -type f -name '*.log' ! -path '$DS_LOG_DIR/adminpanel/out.log' | xargs tail -F"
