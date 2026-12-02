export const CACHE_NAME = "media-cache-v1";

/**
 * @param {Cache} cache
 * @param {string} url unstripped url
 * @returns if it is in the cache
 */
export async function isCached(cache, url) {
  return !!(await cache.match(url, { ignoreSearch: true }));
}

/**
 * Get URL path without query parameters
 * @param {string} url
 * @returns {string}
 */
export function getUrlPath(url) {
  const urlObj = new URL(url);
  return urlObj.origin + urlObj.pathname;
}

/**
 * Check if URL belongs to current book
 * @param {string} url
 * @param {string[]} currentBookUrls
 * @returns {boolean}
 */
export function isFromCurrentBook(url, currentBookUrls) {
  const path = getUrlPath(url);
  return currentBookUrls.some((bookUrl) => getUrlPath(bookUrl) === path);
}

/**
 * Parse the expiration timestamp (in epoch ms) of an S3 presigned URL.
 * Supports SigV4 (`X-Amz-Date` + `X-Amz-Expires`) and SigV2 (`Expires`).
 * @param {string} url
 * @returns {number|null}
 */
export function getPresignedUrlExpiryMs(url) {
  if (!url) return null;

  let urlObj;
  try {
    urlObj = new URL(url);
  } catch (e) {
    return null;
  }

  const amzDate = urlObj.searchParams.get("X-Amz-Date");
  const amzExpires = urlObj.searchParams.get("X-Amz-Expires");
  if (amzDate && amzExpires) {
    const match = amzDate.match(
      /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$/,
    );
    const expiresSeconds = Number.parseInt(amzExpires, 10);
    if (match && Number.isFinite(expiresSeconds)) {
      const [, year, month, day, hour, minute, second] = match;
      const issuedMs = Date.UTC(
        Number(year),
        Number(month) - 1,
        Number(day),
        Number(hour),
        Number(minute),
        Number(second),
      );
      return issuedMs + expiresSeconds * 1000;
    }
  }

  const expires = urlObj.searchParams.get("Expires");
  if (expires) {
    const expiresUnix = Number.parseInt(expires, 10);
    if (Number.isFinite(expiresUnix)) {
      return expiresUnix * 1000;
    }
  }

  return null;
}

/**
 * Returns true if a presigned URL is expired or within `bufferMs` of expiring.
 * @param {string} url
 * @param {number} [bufferMs=600000]
 * @param {number} [nowMs=Date.now()]
 * @returns {boolean}
 */
export function isPresignedUrlExpiringSoon(
  url,
  bufferMs = 10 * 60 * 1000,
  nowMs = Date.now(),
) {
  const expiryMs = getPresignedUrlExpiryMs(url);
  if (expiryMs === null) return false;
  return expiryMs - nowMs <= bufferMs;
}
