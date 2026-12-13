FROM node:22-alpine
WORKDIR /app
COPY package.json ./
RUN npm install --omit=dev && npm cache clean --force
COPY server ./server
COPY web ./web
USER node
ENV HOST=0.0.0.0
EXPOSE 3000
CMD ["node", "server/index.js"]
