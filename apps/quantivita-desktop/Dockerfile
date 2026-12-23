FROM node:22-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginx:alpine
# The image's entrypoint fills in ${QUANTIVITA_API_UPSTREAM} and writes conf.d/default.conf.
COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /app/dist /usr/share/nginx/html
ENV QUANTIVITA_API_UPSTREAM=http://host.docker.internal:8088
EXPOSE 80
