(() => {
  'use strict';
  const $ = (s) => document.querySelector(s);
  const header = $('header');
  const navButton = $('.hamburger');
  const featureButton = $('#features');
  const featureList = $('#feature-list');
  const links = $('#links');

  // 兼容旧的 ?lang=zh / ?lang=en 书签，绝不按浏览器语言强跳爬虫
  if (/^https?:$/.test(location.protocol)) {
    const langParam = new URLSearchParams(location.search).get('lang');
    const inZh = location.pathname === '/zh' || location.pathname.startsWith('/zh/');
    if (langParam === 'zh' && !inZh) {
      location.replace(`/zh${location.pathname === '/' ? '/' : location.pathname}${location.hash}`);
      return;
    }
    if (langParam === 'en' && inZh) {
      const clean = location.pathname.replace(/^\/zh/, '') || '/';
      location.replace(`${clean}${location.hash}`);
      return;
    }
  }

  function menu(open = false, features = false) {
    if (navButton && links) {
      navButton.setAttribute('aria-expanded', String(open));
      links.classList.toggle('open', open);
    }
    if (featureButton && featureList) {
      featureButton.setAttribute('aria-expanded', String(features));
      featureList.hidden = !features;
    }
  }

  if (navButton) navButton.onclick = () => menu(navButton.getAttribute('aria-expanded') !== 'true');
  if (featureButton) featureButton.onclick = () => menu(false, featureList.hidden);
  document.addEventListener('click', (e) => {
    if (!e.target.closest('#features,.hamburger')) menu();
  });
  document.addEventListener('focusin', (e) => {
    if (!e.target.closest('header')) menu();
  });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') menu();
  });

  function onScroll() {
    if (header) header.classList.toggle('scrolled', scrollY > 12);
  }
  window.addEventListener('scroll', onScroll, { passive: true });
  onScroll();

  for (const link of document.querySelectorAll('.locale a')) {
    link.addEventListener('click', () => {
      try {
        localStorage.setItem('cutpro.locale', link.dataset.lang || 'en');
      } catch {}
    });
  }

  // 预埋 DMG 下载点击事件追踪（仅在配置 GA4 后生效，未配置时完全静默）
  document.addEventListener('click', (e) => {
    const link = e.target.closest && e.target.closest('a[href$=".dmg"]');
    if (link && typeof window.gtag === 'function') {
      window.gtag('event', 'download_dmg', {
        link_url: link.href,
        page_path: location.pathname,
      });
    }
  });
})();
