// 生成可离线双击打开、自带原地双语切换的单文件预览包 dist/CutPro.html
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { buildHomeHtml } from './build-site.mjs';

const local = (path) => new URL(path, import.meta.url);
const readText = (path) => readFileSync(local(path), 'utf8');

const html = buildHomeHtml({ lang: 'zh', previewMode: true })
  .replace('<link rel="stylesheet" href="./site.css">', () => `<style>\n${readText('site.css')}</style>`)
  .replace('<script src="./demo.js" defer></script>', '')
  .replace('</body>', () => `<script>\n${readText('demo.js')}</script>\n</body>`)
  .replace(/\s*<link rel="preload"[^>]*>/g, '')
  .replace(/\.\/assets\/([\w.-]+)\.(png|webp|mp4)/g, (_m, name, type) => {
    const mime = type === 'mp4' ? 'video/mp4' : `image/${type}`;
    return `data:${mime};base64,${readFileSync(local(`./assets/${name}.${type}`)).toString('base64')}`;
  });

mkdirSync(local('dist'), { recursive: true });
writeFileSync(local('dist/CutPro.html'), html);
console.log(`已生成离线单文件预览: website/dist/CutPro.html (${Buffer.byteLength(html, 'utf8')} bytes)`);
