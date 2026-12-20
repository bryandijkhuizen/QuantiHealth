FROM node:22-alpine

WORKDIR /app
COPY package*.json ./
RUN npm install --omit=dev
COPY src ./src
COPY public ./public
# scripts/migrate-to-postgres.js runs inside this image (docs/progressa-integration.md §10.10).
COPY scripts ./scripts

ENV PORT=8080
EXPOSE 8080

CMD ["npm", "start"]
