export class AudioEngine {
  constructor(container = null) {
    this.container = container;
    this.loadGeneration = 0;
    this.pendingSeek = null;
    this.isTransitioning = false;
    this._awaitingNewSource = false;
    this.audio = this._createAudioEl();

    this.onTimeUpdate = null;
    this.onTrackEnded = null;
    this.onError = null;
    this.onMetadataLoaded = null;
    this.onPlay = null;
    this.onPlaying = null;
    this.onPause = null;
  }

  get active() {
    return this.audio;
  }
  get duration() {
    if (this._awaitingNewSource) return Number.NaN;
    return this.active.duration;
  }
  get currentTime() {
    if (
      this.pendingSeek !== null &&
      (this._awaitingNewSource || this.active.readyState < 1)
    ) {
      return this.pendingSeek;
    }
    return this.active.currentTime;
  }
  set currentTime(val) {
    this.seek(val);
  }
  get paused() {
    return this.active.paused;
  }

  _createAudioEl() {
    const audio =
      typeof document !== "undefined" &&
      typeof document.createElement === "function"
        ? document.createElement("audio")
        : new Audio();

    audio.crossOrigin = "anonymous";
    audio.preload = "auto";
    audio.playsInline = true;
    audio.setAttribute?.("playsinline", "");
    audio.setAttribute?.("webkit-playsinline", "");

    const mountTarget =
      this.container ||
      (typeof document !== "undefined" ? document.body : null);
    if (mountTarget && typeof mountTarget.appendChild === "function") {
      audio.className = "hidden";
      mountTarget.appendChild(audio);
    }

    audio.addEventListener("timeupdate", () => {
      if (audio === this.active) this._handleTimeUpdate();
    });

    audio.addEventListener("ended", () => {
      if (audio === this.active) this._handleEnded();
    });

    audio.addEventListener("error", () => {
      if (audio === this.active) {
        this.isTransitioning = false;
        this._awaitingNewSource = false;
        if (this.onError) this.onError(audio.error);
      }
    });

    audio.addEventListener("loadedmetadata", () => {
      if (audio === this.active) {
        this._awaitingNewSource = false;
        this._applyPendingSeek();
        if (this.onMetadataLoaded) this.onMetadataLoaded();
      }
    });

    audio.addEventListener("durationchange", () => {
      if (
        audio === this.active &&
        !this._awaitingNewSource &&
        Number.isFinite(audio.duration) &&
        audio.duration > 0 &&
        this.onMetadataLoaded
      ) {
        this.onMetadataLoaded();
      }
    });

    audio.addEventListener("canplay", () => {
      if (audio === this.active && audio.readyState >= 1) {
        this._awaitingNewSource = false;
        this._applyPendingSeek();
        if (this.onMetadataLoaded) this.onMetadataLoaded();
      }
    });

    audio.addEventListener("play", () => {
      if (audio === this.active && this.onPlay) this.onPlay();
    });

    audio.addEventListener("playing", () => {
      if (audio === this.active) {
        this.isTransitioning = false;
        this._awaitingNewSource = false;
        if (this.onPlaying) {
          this.onPlaying();
        } else if (this.onPlay) {
          this.onPlay();
        }
      }
    });

    audio.addEventListener("pause", () => {
      if (audio !== this.active) return;
      if (audio.ended || this.isTransitioning) return;
      if (this.onPause) this.onPause();
    });

    return audio;
  }

  _applyPendingSeek() {
    if (this.pendingSeek === null || this.active.readyState < 1) return;

    const target = this.pendingSeek;
    this.pendingSeek = null;

    if (target <= 0) return;

    const duration = this.active.duration;
    const clamped =
      Number.isFinite(duration) && duration > 0
        ? Math.max(0, Math.min(target, duration))
        : Math.max(0, target);
    this.active.currentTime = clamped;
  }

  /**
   * Load a new audio URL into the single active media element.
   * When `autoPlay` is true, `el.play()` is invoked synchronously right after
   * assigning `el.src` (without `el.load()` or awaiting metadata) so mobile
   * browsers preserve the background audio session across chapter transitions.
   */
  load(url, options = {}) {
    const startOffset =
      typeof options === "number" ? options : options.startOffset || 0;
    const autoPlay =
      typeof options === "object" ? Boolean(options.autoPlay) : false;

    const el = this.active;
    const generation = ++this.loadGeneration;

    this._awaitingNewSource = true;
    this.pendingSeek = Math.max(0, startOffset);
    this.isTransitioning = autoPlay;
    el.src = url;

    if (!autoPlay) {
      el.load();
      return Promise.resolve();
    }

    let playResult;
    try {
      playResult = el.play();
    } catch (err) {
      if (generation === this.loadGeneration) {
        this.isTransitioning = false;
      }
      return Promise.reject(err);
    }

    return Promise.resolve(playResult).then(
      () => {
        if (generation === this.loadGeneration) {
          this.isTransitioning = false;
        }
      },
      (err) => {
        if (generation !== this.loadGeneration) {
          return;
        }
        this.isTransitioning = false;
        throw err;
      },
    );
  }

  play() {
    return this.active.play();
  }

  pause() {
    this.isTransitioning = false;
    this.active.pause();
  }

  toggle() {
    return this.active.paused ? this.play() : this.pause();
  }

  seek(time) {
    if (!Number.isFinite(time)) return;
    if (!this._awaitingNewSource && this.active.readyState >= 1) {
      this.pendingSeek = null;
      this.active.currentTime = time;
    } else {
      this.pendingSeek = Math.max(0, time);
    }
  }

  _handleTimeUpdate() {
    const t = this.active.currentTime;
    const d = this.active.duration;

    if (this.onTimeUpdate) this.onTimeUpdate(t, d);
  }

  _handleEnded() {
    this.isTransitioning = false;
    if (this.onTrackEnded) this.onTrackEnded();
  }
}
