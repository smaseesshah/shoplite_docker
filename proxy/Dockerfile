FROM nginx:1.29.8-alpine3.23-slim

RUN rm -f /etc/nginx/conf.d/default.conf

COPY templates/default.conf.template /etc/nginx/templates/default.conf.template

ENV SERVER_NAME=localhost
ENV FRONTEND_HOST=frontend
ENV FRONTEND_PORT=8080
ENV NGINX_ENVSUBST_OUTPUT_DIR=/etc/nginx/conf.d

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q --spider http://127.0.0.1/health || exit 1

CMD ["nginx", "-g", "daemon off;"]


