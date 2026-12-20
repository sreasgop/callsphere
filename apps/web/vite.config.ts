import fs from 'node:fs';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

const apiTarget = process.env.VITE_API_TARGET || 'http://127.0.0.1:5000';
const sslCertFile = process.env.SSL_CERT_FILE || '';
const sslKeyFile = process.env.SSL_KEY_FILE || '';
const previewPort = Number(process.env.PREVIEW_PORT || '8443');

const httpsConfig =
  sslCertFile && sslKeyFile && fs.existsSync(sslCertFile) && fs.existsSync(sslKeyFile)
    ? {
        cert: fs.readFileSync(sslCertFile),
        key: fs.readFileSync(sslKeyFile),
      }
    : undefined;

const proxyConfig = {
  '/api': {
    target: apiTarget,
    changeOrigin: true,
  },
  '/socket.io': {
    target: apiTarget,
    ws: true,
    changeOrigin: true,
  },
};

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    host: true,
    port: 5173,
    allowedHosts: true,
    proxy: proxyConfig,
  },
  preview: {
    host: true,
    port: previewPort,
    allowedHosts: true,
    https: httpsConfig,
    proxy: proxyConfig,
  },
});
