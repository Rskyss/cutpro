// 全站唯一事实数据源：后续发版只需改此处并重跑 `node website/build-site.mjs && node website/build-preview.mjs`
export const SITE_ORIGIN = 'https://cp.aisoup.ai';
export const STUDIO_URL = 'https://www.aisoup.ai/';
export const STUDIO_NAME = 'AIsoup Lab';
export const AUTHOR_NAME = 'Rsky';
export const GITHUB_REPO_URL = 'https://github.com/Rskyss/cutpro';
export const GITHUB_RELEASES_URL = `${GITHUB_REPO_URL}/releases`;
export const GITHUB_ISSUES_URL = `${GITHUB_REPO_URL}/issues`;
export const LICENSE_URL = `${GITHUB_REPO_URL}/blob/main/LICENSE`;
export const WINDOWS_PREVIEW_URL = `${GITHUB_REPO_URL}/releases/tag/v0.2.4`;

export const APP_NAME = 'CutPro';
export const APP_VERSION = '0.4';
export const APP_TAG = `v${APP_VERSION}`;
export const APP_SIZE = '4.1 MB';
export const APP_MIN_OS = 'macOS 14.0+';
export const APP_ARCH = 'Apple Silicon & Intel';
export const APP_ARCH_ZH = 'Apple 芯片与 Intel 通用';
export const MAX_SCROLL_HEIGHT = '64,000 px';
export const RELEASE_DATE = '2026-12-28';
export const SITE_UPDATED_DATE = '2026-12-28';
export const COMPARE_VERIFIED_DATE = '2026-12';

// 谷歌统计（GA4）与 Google / Bing 站长验证开关位（未填写时零外部脚本请求、零报错）
export const GA_MEASUREMENT_ID = 'G-XGL1TBZZEP'; // 例：'G-XXXXXXXXXX'
export const GOOGLE_SITE_VERIFICATION = 'HZgtCIyJ85ftexihCemJOWOEM96ltyco6r1KM3uV_YA'; // 可选：GSC HTML 标签验证码
export const BING_SITE_VERIFICATION = '77A25FE3C1002FEC200DBA0D5FBA1D3F'; // Bing Webmaster Tools HTML Meta 验证码

export function buildAnalyticsHeadTags() {
  const tags = [];
  if (GOOGLE_SITE_VERIFICATION) {
    tags.push(`<meta name="google-site-verification" content="${escapeHtml(GOOGLE_SITE_VERIFICATION)}">`);
  }
  if (BING_SITE_VERIFICATION) {
    tags.push(`<meta name="msvalidate.01" content="${escapeHtml(BING_SITE_VERIFICATION)}">`);
  }
  if (GA_MEASUREMENT_ID) {
    const safeId = escapeHtml(GA_MEASUREMENT_ID);
    tags.push(
      `<script async src="https://www.googletagmanager.com/gtag/js?id=${safeId}"></script>`,
      `<script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments);}gtag('js',new Date());gtag('config','${safeId}');</script>`
    );
  }
  return tags;
}

export const DOWNLOAD_URL = `${GITHUB_REPO_URL}/releases/download/${APP_TAG}/CutPro-${APP_TAG}-macOS.dmg`;
export const RELEASE_PAGE_URL = `${GITHUB_REPO_URL}/releases/tag/${APP_TAG}`;
export const README_EN_INSTALL_URL = `${GITHUB_REPO_URL}/blob/main/README.md#install-no-coding-required`;
export const README_ZH_INSTALL_URL = `${GITHUB_REPO_URL}/blob/main/README_CN.md#安装与启动`;

export const OG_IMAGE_EN = `${SITE_ORIGIN}/assets/og-en.png`;
export const OG_IMAGE_ZH = `${SITE_ORIGIN}/assets/og-zh.png`;

// 全站 6 对共 12 个核心双语规范路由
export const ROUTES = [
  {
    id: 'home',
    enPath: '/',
    zhPath: '/zh/',
    priority: '1.0',
    changefreq: 'weekly',
    label: { en: 'Home', zh: '首页' },
  },
  {
    id: 'compare',
    enPath: '/compare/',
    zhPath: '/zh/compare/',
    priority: '0.9',
    changefreq: 'monthly',
    label: { en: 'Compare', zh: '竞品对比' },
  },
  {
    id: 'scrolling',
    enPath: '/scrolling-screenshot/',
    zhPath: '/zh/scrolling-screenshot/',
    priority: '0.9',
    changefreq: 'monthly',
    label: { en: 'Scrolling Capture', zh: '滚动长截图' },
  },
  {
    id: 'ocr',
    enPath: '/offline-ocr-translate/',
    zhPath: '/zh/offline-ocr-translate/',
    priority: '0.9',
    changefreq: 'monthly',
    label: { en: 'Offline OCR & AI', zh: '离线提字与翻译' },
  },
  {
    id: 'install',
    enPath: '/install-guide/',
    zhPath: '/zh/install-guide/',
    priority: '0.8',
    changefreq: 'monthly',
    label: { en: 'Install Guide', zh: '安装与权限指南' },
  },
  {
    id: 'changelog',
    enPath: '/changelog/',
    zhPath: '/zh/changelog/',
    priority: '0.8',
    changefreq: 'weekly',
    label: { en: 'Changelog', zh: '更新日志' },
  },
];

export function routeById(id) {
  const found = ROUTES.find((r) => r.id === id);
  if (!found) throw new Error(`Unknown route id: ${id}`);
  return found;
}

export function absUrl(path) {
  return `${SITE_ORIGIN}${path.startsWith('/') ? path : `/${path}`}`;
}

export function escapeHtml(str) {
  return String(str)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

export function buildOrganizationEntity() {
  return {
    '@type': 'Organization',
    '@id': `${STUDIO_URL}#organization`,
    name: STUDIO_NAME,
    url: STUDIO_URL,
    founder: {
      '@type': 'Person',
      name: AUTHOR_NAME,
    },
    sameAs: [GITHUB_REPO_URL],
  };
}

export function buildWebsiteEntity(lang) {
  const isEn = lang === 'en';
  return {
    '@type': 'WebSite',
    '@id': `${SITE_ORIGIN}/#website`,
    name: APP_NAME,
    url: `${SITE_ORIGIN}/`,
    inLanguage: isEn ? 'en' : 'zh-CN',
    publisher: { '@id': `${STUDIO_URL}#organization` },
  };
}

export function buildSoftwareEntity(lang) {
  const isEn = lang === 'en';
  return {
    '@type': 'SoftwareApplication',
    '@id': `${SITE_ORIGIN}/#software`,
    name: APP_NAME,
    applicationCategory: 'UtilitiesApplication',
    operatingSystem: 'macOS 14.0 or later (Apple Silicon & Intel Universal)',
    softwareVersion: APP_VERSION,
    dateModified: RELEASE_DATE,
    fileSize: APP_SIZE,
    license: LICENSE_URL,
    isAccessibleForFree: true,
    downloadUrl: DOWNLOAD_URL,
    installUrl: absUrl(isEn ? '/install-guide/' : '/zh/install-guide/'),
    url: absUrl(isEn ? '/' : '/zh/'),
    image: isEn ? OG_IMAGE_EN : OG_IMAGE_ZH,
    screenshot: isEn ? OG_IMAGE_EN : OG_IMAGE_ZH,
    author: { '@id': `${STUDIO_URL}#organization` },
    publisher: { '@id': `${STUDIO_URL}#organization` },
    description: isEn
      ? `CutPro is a free, open-source native macOS screenshot, scrolling capture (up to ${MAX_SCROLL_HEIGHT}), MP4/GIF screen recording with system & mic audio mixing, offline Apple Vision OCR, in-place translation, and Ask AI utility in ${APP_SIZE}.`
      : `CutPro 是一款约 ${APP_SIZE} 的免费开源 macOS 原生截图工具，集成了最高 ${MAX_SCROLL_HEIGHT} 控速滚动长截图、支持电脑原声与麦克风混音的 MP4/GIF 区域录屏、离线 Apple Vision 文字识别、原位实底覆盖翻译与圈选问 AI。`,
    offers: {
      '@type': 'Offer',
      price: '0',
      priceCurrency: isEn ? 'USD' : 'CNY',
    },
    featureList: isEn
      ? [
          'Editable screenshot annotations (rectangle, circle, arrow, pen, mosaic, text, step numbers)',
          `Paced retina scrolling screenshots up to ${MAX_SCROLL_HEIGHT}`,
          'Automatic fixed toolbar/sidebar cropping and lazy-load ad recovery',
          'Region screen recording to H.264 MP4 (with system audio & microphone voiceover mixing and live mute) or looping GIF',
          '100% offline OCR powered by Apple Vision',
          'Floating pin windows with scroll zoom and opacity control',
          'Zero-popup in-place overlay screenshot translation (BYOK)',
          'Streaming multi-turn Ask AI focused on drawn annotations (BYOK)',
          'Auto system-matched English & Simplified Chinese UI with instant switch in Settings',
        ]
      : [
          '7 大可二次编辑标注工具（矩形、圆形、箭头、画笔、马赛克、文字、序号笔）',
          `最高 ${MAX_SCROLL_HEIGHT} 控速滚动高清长截图`,
          '整窗智能去固定栏、抗懒加载广告断层与动态表情防重拼',
          '区域录屏导出高清 MP4 视频（支持电脑内部原声与麦克风讲解混音及录制中途实时静音）或循环 GIF 动图',
          '基于 Apple Vision 的 100% 本机离线文字识别（OCR）',
          '桌面悬浮贴图（滚轮缩放、调透明与超长图滚动阅读）',
          '零弹窗原位实底覆盖截图翻译（自带 API 密钥）',
          '圈选流式多轮问 AI（自带 API 密钥）',
          '跟随系统自动匹配中英双语界面，支持设置页零重启秒切',
        ],
  };
}

export function buildFaqEntity(items, pageUrl) {
  return {
    '@type': 'FAQPage',
    '@id': `${pageUrl}#faq`,
    mainEntity: items.map((item) => ({
      '@type': 'Question',
      name: item.q,
      acceptedAnswer: {
        '@type': 'Answer',
        text: item.aText ?? item.a,
      },
    })),
  };
}

export function buildBreadcrumbEntity(crumbs, pageUrl) {
  return {
    '@type': 'BreadcrumbList',
    '@id': `${pageUrl}#breadcrumb`,
    itemListElement: crumbs.map((c, idx) => ({
      '@type': 'ListItem',
      position: idx + 1,
      name: c.name,
      item: c.url,
    })),
  };
}

export function buildHowToEntity({ id, name, description, steps }) {
  return {
    '@type': 'HowTo',
    '@id': `${id}#howto`,
    name,
    description,
    step: steps.map((s, idx) => ({
      '@type': 'HowToStep',
      position: idx + 1,
      name: s.title,
      text: s.text,
    })),
  };
}

export function buildSeoHeadTags({
  lang,
  routeId,
  title,
  description,
  ogImageAlt,
  assetPrefix,
  jsonLdGraph,
  includeManifest = false,
}) {
  const isEn = lang === 'en';
  const route = routeById(routeId);
  const enUrl = absUrl(route.enPath);
  const zhUrl = absUrl(route.zhPath);
  const canonicalUrl = isEn ? enUrl : zhUrl;
  const ogImage = isEn ? OG_IMAGE_EN : OG_IMAGE_ZH;
  const ogLocale = isEn ? 'en_US' : 'zh_CN';
  const ogAltLocale = isEn ? 'zh_CN' : 'en_US';
  const jsonText = JSON.stringify({ '@context': 'https://schema.org', '@graph': jsonLdGraph })
    .replaceAll('</script', '<\\/script');

  return [
    `<title>${escapeHtml(title)}</title>`,
    `<meta name="description" content="${escapeHtml(description)}">`,
    `<meta name="robots" content="index, follow, max-image-preview:large, max-snippet:-1">`,
    `<meta name="theme-color" content="#ffffff">`,
    `<meta name="author" content="${escapeHtml(AUTHOR_NAME)} (${escapeHtml(STUDIO_NAME)})">`,
    `<link rel="canonical" href="${canonicalUrl}">`,
    `<link rel="alternate" hreflang="en" href="${enUrl}">`,
    `<link rel="alternate" hreflang="zh-CN" href="${zhUrl}">`,
    `<link rel="alternate" hreflang="x-default" href="${enUrl}">`,
    `<link rel="icon" type="image/png" sizes="32x32" href="${assetPrefix}assets/favicon-32.png">`,
    `<link rel="icon" type="image/png" sizes="192x192" href="${assetPrefix}assets/icon-192.png">`,
    `<link rel="apple-touch-icon" sizes="180x180" href="${assetPrefix}assets/apple-touch-icon.png">`,
    ...(includeManifest ? [`<link rel="manifest" href="${assetPrefix}site.webmanifest">`] : []),
    `<meta property="og:type" content="website">`,
    `<meta property="og:site_name" content="${APP_NAME}">`,
    `<meta property="og:locale" content="${ogLocale}">`,
    `<meta property="og:locale:alternate" content="${ogAltLocale}">`,
    `<meta property="og:title" content="${escapeHtml(title)}">`,
    `<meta property="og:description" content="${escapeHtml(description)}">`,
    `<meta property="og:url" content="${canonicalUrl}">`,
    `<meta property="og:image" content="${ogImage}">`,
    `<meta property="og:image:secure_url" content="${ogImage}">`,
    `<meta property="og:image:type" content="image/png">`,
    `<meta property="og:image:width" content="1200">`,
    `<meta property="og:image:height" content="630">`,
    `<meta property="og:image:alt" content="${escapeHtml(ogImageAlt)}">`,
    `<meta name="twitter:card" content="summary_large_image">`,
    `<meta name="twitter:title" content="${escapeHtml(title)}">`,
    `<meta name="twitter:description" content="${escapeHtml(description)}">`,
    `<meta name="twitter:image" content="${ogImage}">`,
    `<meta name="twitter:image:alt" content="${escapeHtml(ogImageAlt)}">`,
    ...buildAnalyticsHeadTags(),
    `<script type="application/ld+json">${jsonText}</script>`,
  ].join('\n  ');
}
