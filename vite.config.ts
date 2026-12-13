import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';
import { readFile } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import { fileURLToPath, URL } from 'node:url';

// 版本號的唯一來源：package.json 的 version（訂版時修改）
const APP_VERSION: string = JSON.parse(
  readFileSync(new URL('./package.json', import.meta.url), 'utf8'),
).version;

// release-note.md 中「不給家長看」的段落：標題（### 開頭）包含以下文字的整段，
// 在建置時就移除，不會進入網站的 JS 檔。
const HIDDEN_SECTIONS = ['(Deployment)', '(Infra)'];

function toPublicReleaseNote(md: string): string {
  // 先移除 HTML 註解（檔案開頭的寫作規則也在註解裡，裡面有 ### 標題，必須先拿掉）
  const withoutComments = md.replace(/<!--[\s\S]*?-->/g, '');
  const out: string[] = [];
  let hiding = false;
  for (const line of withoutComments.split(/\r?\n/)) {
    // 遇到任何標題（#、##、###）就重新判斷：只有命中的 ### 段落要隱藏
    if (/^#{1,3}\s/.test(line)) {
      hiding = /^###\s/.test(line) && HIDDEN_SECTIONS.some((h) => line.includes(h));
    }
    if (!hiding) out.push(line);
  }
  return dropEmptyVersions(out).join('\n').trim() + '\n';
}

// 移除沒有任何可見內容的版本（## 標題底下只剩空行），
// 例如只有部署／技術調整的版本，過濾後就不會留下空的版本標題
function dropEmptyVersions(lines: string[]): string[] {
  const result: string[] = [];
  let block: string[] = [];
  const flush = () => {
    const isVersion = block.length > 0 && /^##\s/.test(block[0]);
    const hasContent = block.slice(1).some((l) => l.trim() !== '');
    if (!isVersion || hasContent) result.push(...block);
    block = [];
  };
  for (const line of lines) {
    if (/^##\s/.test(line)) flush();
    block.push(line);
  }
  flush();
  return result;
}

// 讓 `import x from '.../release-note.md?raw'` 拿到的是過濾後的內容
function publicReleaseNotePlugin(): Plugin {
  return {
    name: 'fuyufc:public-release-note',
    enforce: 'pre',
    async load(id) {
      if (!/[\\/]release-note\.md\?raw$/.test(id)) return null;
      const md = await readFile(id.replace(/\?raw$/, ''), 'utf8');
      // 訂版檢查：release-note 最上面若是正式版本（## vX.Y.Z），版號要和 package.json 一致；
      // 還沒訂版的段落（例如 ## unstaging）不檢查
      const firstHeading = md.replace(/<!--[\s\S]*?-->/g, '').match(/^##\s.*$/m)?.[0] ?? '';
      const topVersion = firstHeading.match(/^##\s+v(\d+\.\d+\.\d+)/)?.[1];
      if (topVersion && topVersion !== APP_VERSION) {
        this.warn(
          `⚠️ 版本號不一致：release-note.md 最新版本是 v${topVersion}，package.json 是 ${APP_VERSION}。訂版時兩者要一起修改。`,
        );
      }
      return `export default ${JSON.stringify(toPublicReleaseNote(md))};`;
    },
  };
}

// https://vitejs.dev/config/
export default defineConfig({
  plugins: [publicReleaseNotePlugin(), react()],
  // 程式中以 __APP_VERSION__ 取得版本號（型別宣告在 src/vite-env.d.ts）
  define: {
    __APP_VERSION__: JSON.stringify(APP_VERSION),
  },
  resolve: {
    alias: {
      '@': fileURLToPath(new URL('./src', import.meta.url)),
    },
  },
  optimizeDeps: {
    exclude: ['lucide-react'],
  },
});
