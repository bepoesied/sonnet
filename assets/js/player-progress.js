import { isPresignedUrlExpiringSoon } from "./cache-utils.js";

export const progressSync = {
  getLocalStorageProgress() {
    try {
      const progress = JSON.parse(localStorage.getItem(this.progressKey));

      if (!progress || progress.sig !== this.progressSignature) {
        return null;
      }

      return progress;
    } catch (e) {
      return null;
    }
  },

  updateLocalStorageProgress(cid, off, ts) {
    const progress = {
      cid,
      off,
      sig: this.progressSignature,
      ts: ts || new Date().toISOString(),
    };

    try {
      localStorage.setItem(this.progressKey, JSON.stringify(progress));
    } catch (e) {}

    return progress;
  },

  buildProgressSignature() {
    return JSON.stringify(
      this.book.chapters.map((chapter) => [
        chapter.id,
        chapter.media_asset_id,
        chapter.duration_ms,
      ]),
    );
  },

  getCurrentPositionMs() {
    return Math.floor((this.engine.currentTime || 0) * 1000);
  },

  async save(force = false) {
    if (!this.state.chapter) return;
    const off = this.getCurrentPositionMs();
    const local = this.updateLocalStorageProgress(this.state.chapter.id, off);

    if (
      !force &&
      Date.now() - this.state.lastSync < this.constructor.SYNC_INTERVAL_MS
    ) {
      return;
    }

    this.state.lastSync = Date.now();
    return this.saveLocalToServer(local, force);
  },

  async saveLocalToServer(local, force = false) {
    return this.api(
      "progress",
      { chapter_id: local.cid, offset_ms: local.off, updated_at: local.ts },
      force,
    );
  },

  ensureSyncScheduled() {
    if (this._syncTimer || !this.state.isPlaying) return;

    this._syncTimer = setTimeout(() => {
      this._syncTimer = null;
      if (this.state.isPlaying) {
        this.sync();
      }
    }, this.constructor.SYNC_RETRY_MS);
  },

  clearSyncTimer() {
    if (this._syncTimer) {
      clearTimeout(this._syncTimer);
      this._syncTimer = null;
    }
  },

  async sync() {
    this.clearSyncTimer();

    try {
      const res = await this.fetchWithAuth(
        `/api/books/${this.book.id}/progress`,
        { headers: { "X-CSRF-Token": this.csrf } },
      );

      if (res && res.ok) {
        const remote = await res.json();
        const local = this.getLocalStorageProgress();
        const seekLock =
          Date.now() - this.state.lastManualSeek <
          this.constructor.SEEK_LOCK_MS;

        if (this.shouldSyncLocalToServer(local, remote)) {
          await this.saveLocalToServer(local);
        } else if (
          !this.engine.isTransitioning &&
          this.shouldSyncServerToLocal(local, remote, seekLock)
        ) {
          this.syncPositionFromServer(remote);
        }
      }
    } catch (e) {}

    if (this.state.isPlaying) {
      this.ensureSyncScheduled();
    }
  },

  shouldSyncLocalToServer(local, remote) {
    return (
      remote.updated_at &&
      local &&
      new Date(local.ts) > new Date(remote.updated_at)
    );
  },

  shouldSyncServerToLocal(local, remote, seekLock) {
    return (
      !seekLock &&
      remote.chapter_id &&
      (!local || new Date(remote.updated_at) > new Date(local.ts))
    );
  },

  syncPositionFromServer(remote) {
    if (
      !this.state.chapter ||
      remote.chapter_id !== this.state.chapter.id ||
      Math.abs(remote.offset_ms - this.getCurrentPositionMs()) > 5000
    ) {
      this.goTo(remote.chapter_id, remote.offset_ms);
    }
  },

  hasExpiringUpcomingUrls() {
    const bufferMs = this.constructor.URL_REFRESH_BUFFER_MS;
    if (
      this.book.cover_url &&
      isPresignedUrlExpiringSoon(this.book.cover_url, bufferMs)
    ) {
      return true;
    }

    const currentIndex = this.state.chapter
      ? this.findChapterIndex(this.state.chapter.id)
      : 0;
    const start = Math.max(0, currentIndex);
    const end = Math.min(
      this.book.chapters.length,
      start + this.constructor.CACHE_LOOKAHEAD + 1,
    );

    for (let i = start; i < end; i++) {
      if (
        isPresignedUrlExpiringSoon(this.book.chapters[i].audio_url, bufferMs)
      ) {
        return true;
      }
    }

    return false;
  },

  maybeRefreshUrlsProactively() {
    const now = Date.now();
    if (
      this._urlRefreshPromise ||
      now - (this._lastUrlRefreshAttempt || 0) <
        this.constructor.URL_REFRESH_COOLDOWN_MS
    ) {
      return Promise.resolve(false);
    }

    if (!this.hasExpiringUpcomingUrls()) {
      return Promise.resolve(false);
    }

    return this.refreshBookUrls();
  },

  refreshBookUrls() {
    if (this._urlRefreshPromise) {
      return this._urlRefreshPromise;
    }

    this._lastUrlRefreshAttempt = Date.now();
    this._urlRefreshPromise = (async () => {
      try {
        const res = await this.fetchWithAuth(`/api/books/${this.book.id}`, {
          headers: { "X-CSRF-Token": this.csrf },
        });
        if (!res || !res.ok) return false;

        const data = await res.json();
        if (!Array.isArray(data?.chapters)) return false;

        const urlByChapterId = new Map(
          data.chapters.map((chapter) => [chapter.id, chapter.audio_url]),
        );

        for (const chapter of this.book.chapters) {
          const freshUrl = urlByChapterId.get(chapter.id);
          if (freshUrl) {
            chapter.audio_url = freshUrl;
          }
        }

        if (data.cover_url) {
          this.book.cover_url = data.cover_url;
        }

        if (this.el["chapter-list"]) {
          this.el["chapter-list"].querySelectorAll("a").forEach((link) => {
            const chapterId = Number.parseInt(link.dataset.chapterId, 10);
            const freshUrl = urlByChapterId.get(chapterId);
            if (freshUrl) {
              link.dataset.audioUrl = freshUrl;
            }
          });
        }

        return true;
      } catch (e) {
        return false;
      } finally {
        this._urlRefreshPromise = null;
      }
    })();

    return this._urlRefreshPromise;
  },

  async api(path, body = {}, alive = false) {
    await this.fetchWithAuth(`/api/books/${this.book.id}/${path}`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": this.csrf,
      },
      body: JSON.stringify(body),
      keepalive: alive,
    });
  },

  async fetchWithAuth(url, options) {
    try {
      const res = await fetch(url, options);

      if (res.status === 401 || res.status === 403) {
        // Never navigate away while backgrounded — doing so kills active cached playback.
        if (
          typeof document === "undefined" ||
          document.visibilityState === "visible"
        ) {
          window.location.href = "/auth/authorize";
        }
        return null;
      }

      return res;
    } catch (e) {
      return null;
    }
  },
};
