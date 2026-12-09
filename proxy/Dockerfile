FROM nginx:alpine-slim

RUN rm -f /etc/nginx/conf.d/default.conf

COPY templates/default.conf.template /etc/nginx/templates/default.conf.template

# Default environment variables for upstream hosts/ports (override in docker-compose or K8s)
ENV FRONTEND_HOST=frontend \
    FRONTEND_PORT=80 \
    API_HOST=api \
    API_PORT=3000 \
    NGINX_ENVSUBST_OUTPUT_DIR=/etc/nginx/conf.d

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q --spider http://127.0.0.1/health || exit 1

CMD ["nginx", "-g", "daemon off;"]


