# frontend: the Angular website served by Nginx
# Multi-stage build: stage 1 builds the website (needs Node), stage 2 only serves the files (Nginx).

# ---------- stage 1: build ----------
FROM node:22-alpine AS build
WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npx ng build --configuration production

# ---------- stage 2: serve ----------
# the "unprivileged" Nginx does not need root (it listens on 8080 instead of 80)
FROM nginxinc/nginx-unprivileged:stable-alpine

# Security: pull the patched packages that were released after the base image was built.
# brotli-libs comes from the Alpine repos; nginx comes from nginx.org (the base image installs
# it with a one-off -X repository, so we pass the same repository here). If nothing newer
# exists yet, "apk upgrade" simply does nothing.
USER root
RUN apk upgrade --no-cache -X "https://nginx.org/packages/alpine/v$(grep -Eo '^[0-9]+\.[0-9]+' /etc/alpine-release)/main"
# the base image runs as uid 101 (the "nginx" user); go back to it
USER 101

COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist/frontend/browser /usr/share/nginx/html

EXPOSE 8080
