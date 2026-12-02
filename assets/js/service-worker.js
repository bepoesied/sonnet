import { CacheableResponsePlugin } from "workbox-cacheable-response";
import { RangeRequestsPlugin } from "workbox-range-requests";
import { registerRoute } from "workbox-routing";
import { CacheFirst } from "workbox-strategies";
import {
  CACHE_NAME,
  isCached,
  getUrlPath,
  isFromCurrentBook,
} from "./cache-utils.js";

const log = (message, data) => {
  self.clients.matchAll().then((clients) => {
    clients.forEach((client) => {
      client.postMessage({ type: "SW_LOG", message, data });
    });
  });
};

const isPresignedUrl = ({ url }) => {
  return (
    url.searchParams.has("X-Amz-Signature") ||
    url.searchParams.has("Signature") ||
    url.searchParams.has("AWSAccessKeyId")
  );
};

function createCacheStrategy() {
  return new CacheFirst({
    cacheName: CACHE_NAME,
    matchOptions: {
      ignoreSearch: true,
    },
    fetchOptions: {
      mode: "cors",
    },
    plugins: [
      new CacheableResponsePlugin({
        statuses: [200],
      }),
      new RangeRequestsPlugin(),
    ],
  });
}

const inFlightCaches = new Map();

async function cacheBookFiles(urls) {
  const cache = await caches.open(CACHE_NAME);

  for (const url of urls) {
    await cacheFileIfNotCached(cache, url);
  }
}

async function cacheUrls(urls) {
  const cache = await caches.open(CACHE_NAME);

  for (const url of urls) {
    await cacheFileIfNotCached(cache, url);
  }
}

async function warmUp(url) {
  const cache = await caches.open(CACHE_NAME);

  if (url) {
    await cacheFileIfNotCached(cache, url);
  }
}

async function cacheFileIfNotCached(cache, url) {
  try {
    const cached = await isCached(cache, url);
    if (!cached) {
      await cacheFile(cache, url);
    }
  } catch (error) {
    logCacheError(url, error);
  }
}

async function cacheFile(cache, url) {
  const pathKey = getUrlPath(url);
  if (inFlightCaches.has(pathKey)) {
    return inFlightCaches.get(pathKey);
  }

  const task = (async () => {
    log("[SW] Caching file", url);

    try {
      const response = await fetch(url, {
        mode: "cors",
        cache: "no-store",
      });

      if (!response.ok) {
        throw new Error(`Failed to fetch: ${response.status}`);
      }

      await cache.put(url, response);
      notifyClientsFileCached(url);
    } catch (error) {
      logCacheError(url, error);
      throw error;
    } finally {
      inFlightCaches.delete(pathKey);
    }
  })();

  inFlightCaches.set(pathKey, task);
  return task;
}

function notifyClientsFileCached(url) {
  self.clients.matchAll().then((clients) => {
    clients.forEach((client) => {
      client.postMessage({ type: "FILE_CACHED", url });
    });
  });
}

function logCacheError(url, error) {
  log("[SW] Failed to cache file", { url, error: error.message });
}

async function clearPlayedChapters(playedUrls) {
  try {
    const cache = await caches.open(CACHE_NAME);
    const keys = await cache.keys();
    const playedPaths = playedUrls.map(getUrlPath);

    for (const request of keys) {
      const requestPath = getUrlPath(request.url);
      if (playedPaths.includes(requestPath)) {
        log("[SW] Deleting played chapter", request.url);
        await cache.delete(request);
      }
    }

    self.clients.matchAll().then((clients) => {
      clients.forEach((client) => {
        client.postMessage({ type: "PLAYED_CHAPTERS_CLEARED" });
      });
    });
  } catch (error) {
    log("[SW] Error clearing played chapters", error.message);
  }
}

async function clearOtherBooks(currentBookUrls) {
  try {
    const cache = await caches.open(CACHE_NAME);
    const keys = await cache.keys();

    for (const request of keys) {
      if (!isFromCurrentBook(request.url, currentBookUrls)) {
        log("[SW] Deleting other book", request.url);
        await cache.delete(request);
      }
    }

    self.clients.matchAll().then((clients) => {
      clients.forEach((client) => {
        client.postMessage({ type: "OTHER_BOOKS_CLEARED" });
      });
    });
  } catch (error) {
    log("[SW] Error clearing other books", error.message);
  }
}

log("[SW] Service worker loaded");
registerRoute(isPresignedUrl, createCacheStrategy());

self.addEventListener("install", (event) => {
  log("[SW] Install");
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  log("[SW] Activate");
  event.waitUntil(self.clients.claim());
});

async function clearAllCaches() {
  const cacheNames = await caches.keys();
  await Promise.all(
    cacheNames.map((cacheName) => {
      log("[SW] Deleting cache", cacheName);
      return caches.delete(cacheName);
    }),
  );

  const clients = await self.clients.matchAll();
  clients.forEach((client) => {
    client.postMessage({ type: "CACHE_CLEARED" });
  });
}

self.addEventListener("message", (event) => {
  const data = event.data;
  if (!data || !data.type) return;

  let work = null;

  if (data.type === "CACHE_BOOK_FILES") {
    work = cacheBookFiles(data.urls || []);
  } else if (data.type === "CACHE_CHAPTER_URLS") {
    work = cacheUrls(data.urls || []);
  } else if (data.type === "CACHE_URLS" && Array.isArray(data.urls)) {
    work = cacheUrls(data.urls);
  } else if (data.type === "CACHE_ENTIRE_BOOK") {
    work = cacheUrls(data.urls || []);
  } else if (data.type === "WARM_UP") {
    work = warmUp(data.url);
  } else if (data.type === "CLEAR_PLAYED_CHAPTERS") {
    work = clearPlayedChapters(data.urls || []);
  } else if (data.type === "CLEAR_OTHER_BOOKS") {
    work = clearOtherBooks(data.currentBookUrls || []);
  } else if (data.type === "CLEAR_CACHE") {
    work = clearAllCaches();
  }

  if (work && typeof event.waitUntil === "function") {
    event.waitUntil(work);
  }
});
