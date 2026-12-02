export const mediaSessionControls = {
  registerMediaSessionHandlers() {
    if (!("mediaSession" in navigator) || this._mediaSessionHandlersBound) {
      return;
    }

    this._mediaSessionHandlersBound = true;
    this.setMediaSessionAction("play", () => this.play());
    this.setMediaSessionAction("pause", () => this.pause());
    this.setMediaSessionAction("seekto", (details) => {
      if (details.seekTime != null) this.seekTo(details.seekTime);
    });
    this.setMediaSessionAction("seekbackward", () =>
      this.seek(this.constructor.SEEK_BACKWARD),
    );
    this.setMediaSessionAction("seekforward", () =>
      this.seek(this.constructor.SEEK_FORWARD),
    );
    this.setMediaSessionAction("previoustrack", () => this.jump(-1));
    this.setMediaSessionAction("nexttrack", () => this.jump(1));
  },

  updateMediaMetadata() {
    if (!("mediaSession" in navigator)) return;

    this.registerMediaSessionHandlers();

    if (typeof MediaMetadata !== "undefined") {
      navigator.mediaSession.metadata = new MediaMetadata({
        title: this.book.title,
        artist: this.book.author,
        album: this.state.chapter?.title,
        artwork: this.book.cover_url
          ? [{ src: this.book.cover_url, sizes: "512x512", type: "image/jpeg" }]
          : [],
      });
    }
  },

  setMediaSessionAction(action, handler) {
    try {
      navigator.mediaSession.setActionHandler(action, handler);
    } catch (e) {}
  },

  jump(n) {
    const idx = this.findChapterIndex(this.state.chapter?.id);
    if (idx !== -1 && this.book.chapters[idx + n]) {
      this.goTo(this.book.chapters[idx + n].id, 0, true);
    }
  },

  updatePlayState(on) {
    this.el["play-icon"]?.classList.toggle("hidden", on);
    this.el["pause-icon"]?.classList.toggle("hidden", !on);

    if ("mediaSession" in navigator) {
      navigator.mediaSession.playbackState = on ? "playing" : "paused";
    }
  },

  updateMediaPosition(positionOverride = null, durationOverride = null) {
    if (
      !("mediaSession" in navigator) ||
      typeof navigator.mediaSession.setPositionState !== "function"
    ) {
      return;
    }

    const duration =
      Number.isFinite(durationOverride) && durationOverride > 0
        ? durationOverride
        : Number.isFinite(this.engine.duration) && this.engine.duration > 0
          ? this.engine.duration
          : this.state.chapter?.duration_ms
            ? this.state.chapter.duration_ms / 1000
            : 0;

    if (!Number.isFinite(duration) || duration <= 0) return;

    const rawPosition = Number.isFinite(positionOverride)
      ? positionOverride
      : this.engine.currentTime;
    const position = Math.min(
      Math.max(0, Number.isFinite(rawPosition) ? rawPosition : 0),
      duration,
    );
    const playbackRate =
      Number.isFinite(this.engine.active.playbackRate) &&
      this.engine.active.playbackRate > 0
        ? this.engine.active.playbackRate
        : 1;

    try {
      navigator.mediaSession.setPositionState({
        duration,
        playbackRate,
        position,
      });
    } catch (e) {}
  },
};
