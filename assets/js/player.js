import { AudioEngine } from "./audio-engine.js";
import { cacheActions } from "./player-cache.js";
import { mediaSessionControls } from "./player-media-session.js";
import { progressSync } from "./player-progress.js";
import { playerUI } from "./player-ui.js";

/**
 * @typedef {Object} Chapter
 * @property {number} id
 * @property {string} title
 * @property {number} start_ms
 * @property {number} end_ms
 * @property {number} media_asset_id
 * @property {string} audio_url
 * @property {number} duration_ms
 */

/**
 * @typedef {Object} BookData
 * @property {number} id
 * @property {string} title
 * @property {string} cover_url
 * @property {Chapter[]} chapters
 * @property {boolean} is_completed
 * @property {Object} [progress]
 */

/**
 * @typedef {Object} PlayerState
 * @property {Chapter|null} chapter - Current active chapter
 * @property {boolean} isPlaying - Toggle state for playback
 * @property {boolean} isDragging - Guard for seek bar updates
 * @property {number} sleepTarget - Target accumulated time in seconds
 * @property {number} sleepAccumulated - Accumulated time in seconds since sleep set
 * @property {boolean} sleepAtEndOfChapter - Pause when current chapter ends
 * @property {number} lastSync - Timestamp of last API sync
 * @property {number} lastPosition - Cached audio currentTime
 * @property {number} lastManualSeek - Timestamp of last user seek
 * @property {number|null} warmedChapterId - Chapter ID for which SW warmup ran
 * @property {number|null} recoveryAttemptedForChapterId - Chapter ID already retried after error
 */

export class AudioPlayer {
  static SEEK_FORWARD = 10;
  static SEEK_BACKWARD = -11;
  static SEEK_THRESHOLD_END = 0.5;
  static SYNC_INTERVAL_MS = 30000;
  static SYNC_RETRY_MS = 60000;
  static SEEK_LOCK_MS = 10000;
  static CACHE_LOOKAHEAD = 4;
  static SW_WARMUP_LEAD_SECONDS = 20;
  static URL_REFRESH_BUFFER_MS = 10 * 60 * 1000;
  static URL_REFRESH_COOLDOWN_MS = 60 * 1000;

  constructor(root = document.getElementById("player-root")) {
    this.root = root;
    if (!this.root) return;

    this.book = JSON.parse(this.root.dataset.book);
    this.engine = new AudioEngine(this.root);
    this.csrf = document.querySelector("meta[name='csrf-token']")?.content;
    this.progressKey = `progress_${this.book.id}`;
    this.progressSignature = this.buildProgressSignature();

    this.state = {
      chapter: null,
      isPlaying: false,
      isDragging: false,
      sleepTarget: 0,
      sleepAccumulated: 0,
      sleepAtEndOfChapter: false,
      sleepTriggered: false,
      lastSync: 0,
      lastPosition: 0,
      lastManualSeek: 0,
      warmedChapterId: null,
      recoveryAttemptedForChapterId: null,
    };

    this._syncTimer = null;
    this._urlRefreshPromise = null;
    this._lastUrlRefreshAttempt = 0;
    this._recovering = false;
    this._mediaSessionHandlersBound = false;
    this.el = {};

    this.engine.onTimeUpdate = () => this.onTimeUpdate();
    this.engine.onTrackEnded = () => this.onEnded();
    this.engine.onError = () => this.handleEngineError();
    this.engine.onMetadataLoaded = () => this.onMetadataLoaded();
    this.engine.onPlay = () => {
      this.state.isPlaying = true;
      this.updatePlayState(true);
      this.updateMediaPosition();
      this.ensureSyncScheduled();
    };
    this.engine.onPlaying = () => {
      this.state.recoveryAttemptedForChapterId = null;
      this.state.isPlaying = true;
      this.updatePlayState(true);
      this.updateMediaPosition();
      this.ensureSyncScheduled();
    };
    this.engine.onPause = () => {
      this.state.isPlaying = false;
      this.clearSyncTimer();
      this.updatePlayState(false);
    };

    this.init();
  }

  init() {
    this.bindElements();
    this.setupListeners();
    this.loadInitialState();
  }

  async loadInitialState() {
    try {
      this.renderUI();
      const { chapterId, offsetMs } = this.getStartingPosition();
      if (chapterId) await this.goTo(chapterId, offsetMs, false);

      this.updateCompletionUI();
      this.showLayer("player-ui");
      this.sync();
    } catch (e) {
      this.showErr("Failed to initialize player");
    }
  }

  getStartingPosition() {
    const local = this.getLocalStorageProgress();
    const remote = this.book.progress;
    let start = remote;

    if (
      local &&
      (!remote || new Date(local.ts) > new Date(remote.updated_at))
    ) {
      start = { chapter_id: local.cid, offset_ms: local.off };
    }

    return {
      chapterId: start?.chapter_id || this.book.chapters[0]?.id,
      offsetMs: start?.offset_ms || 0,
    };
  }

  goTo(cid, ms = 0, autoPlay = false) {
    const chapter = this.findChapter(cid);
    if (!chapter) return Promise.resolve();

    const startSeconds = Math.max(0, (ms || 0) / 1000);
    const shouldPlay = Boolean(autoPlay || this.state.isPlaying);
    const isSameChapter = this.state.chapter?.id === chapter.id;

    this.state.recoveryAttemptedForChapterId = null;
    this.state.warmedChapterId = null;
    this.updateChapter(chapter);
    this.state.lastPosition = startSeconds;

    const fallbackDuration = chapter.duration_ms
      ? chapter.duration_ms / 1000
      : 0;
    this.updateSeekBar(startSeconds, fallbackDuration);

    if (shouldPlay) {
      this.state.sleepTriggered = false;
      this.state.isPlaying = true;
      this.updatePlayState(true);
    }

    let playPromise;
    if (isSameChapter && this.engine.active.src) {
      this.engine.seek(startSeconds);
      playPromise = shouldPlay ? this.engine.play() : Promise.resolve();
    } else {
      // Keep chapter transitions synchronous up to el.play() so backgrounded
      // mobile browsers preserve the active audio & media session.
      playPromise = this.engine.load(chapter.audio_url, {
        startOffset: startSeconds,
        autoPlay: shouldPlay,
      });
    }

    this.updateMediaPosition(startSeconds, fallbackDuration);
    this.checkCache();
    this.cacheCurrentAndNext();
    this.maybeRefreshUrlsProactively();

    if (!shouldPlay) return Promise.resolve();

    return this.handlePlayPromise(playPromise, chapter);
  }

  findChapter(cid) {
    return this.book.chapters.find((x) => x.id === cid);
  }

  setPosition(ms) {
    const seconds = Math.max(0, (ms || 0) / 1000);
    this.engine.seek(seconds);
    this.state.lastPosition = seconds;
  }

  updateChapter(chapter) {
    this.state.chapter = chapter;
    if (this.el["current-chapter-title"]) {
      this.el["current-chapter-title"].textContent = chapter.title;
    }
    this.updateActiveChapterUI();
    this.updateMediaMetadata();
  }

  play() {
    if (!this.state.chapter) return Promise.resolve();

    if (this.book.is_completed) {
      this.book.is_completed = false;
      this.updateCompletionUI();
      this.api("incomplete");
      return this.goTo(this.book.chapters[0].id, 0, true);
    }

    this.showLayer("player-ui");
    this.state.recoveryAttemptedForChapterId = null;
    this.state.sleepTriggered = false;
    this.state.isPlaying = true;
    this.updatePlayState(true);

    const chapter = this.state.chapter;
    const playPromise = this.engine.active.src
      ? this.engine.play()
      : this.engine.load(chapter.audio_url, {
          startOffset: this.state.lastPosition || 0,
          autoPlay: true,
        });

    return this.handlePlayPromise(playPromise, chapter);
  }

  async handlePlayPromise(playPromise, chapter) {
    try {
      await playPromise;
      if (this.state.chapter?.id !== chapter.id) return;
      this.state.isPlaying = true;
      this.updatePlayState(true);
      this.ensureSyncScheduled();
    } catch (e) {
      if (this.state.chapter?.id !== chapter.id) return;
      if (e?.name === "AbortError") return;

      if (e?.name === "NotAllowedError") {
        this.state.isPlaying = false;
        this.clearSyncTimer();
        this.updatePlayState(false);
        return;
      }

      await this.recoverFromPlaybackError(chapter);
    }
  }

  handleEngineError() {
    if (!this.state.chapter) return;
    this.recoverFromPlaybackError(this.state.chapter);
  }

  async recoverFromPlaybackError(chapter) {
    if (!chapter || this._recovering) return;

    if (this.state.recoveryAttemptedForChapterId === chapter.id) {
      this.state.isPlaying = false;
      this.clearSyncTimer();
      this.updatePlayState(false);
      this.showErr("Playback failed");
      return;
    }

    this._recovering = true;
    this.state.recoveryAttemptedForChapterId = chapter.id;

    const resumeSeconds =
      this.engine.currentTime || this.state.lastPosition || 0;
    const shouldResume = this.state.isPlaying;

    try {
      await this.refreshBookUrls();
      if (this.state.chapter?.id !== chapter.id) return;

      const updatedChapter = this.findChapter(chapter.id) || chapter;
      this.state.chapter = updatedChapter;

      const retryPromise = this.engine.load(updatedChapter.audio_url, {
        startOffset: resumeSeconds,
        autoPlay: shouldResume,
      });

      this._recovering = false;

      if (shouldResume) {
        await this.handlePlayPromise(retryPromise, updatedChapter);
      }
    } catch (e) {
      this._recovering = false;
      if (this.state.chapter?.id === chapter.id) {
        this.state.isPlaying = false;
        this.clearSyncTimer();
        this.updatePlayState(false);
        this.showErr("Playback failed");
      }
    } finally {
      this._recovering = false;
    }
  }

  pause() {
    this.engine.pause();
    this.state.isPlaying = false;
    this.clearSyncTimer();
    this.updatePlayState(false);
    this.save();
  }

  toggle() {
    this.engine.paused ? this.play() : this.pause();
  }

  seek(s) {
    if (!this.engine.duration) return;
    const oldTime = this.engine.currentTime;
    const nextTime = Math.max(
      0,
      Math.min(this.engine.currentTime + s, this.engine.duration),
    );
    this.engine.seek(nextTime);
    const seekDelta = nextTime - oldTime;
    if (
      seekDelta > 0 &&
      this.state.sleepTarget > 0 &&
      !this.state.sleepAtEndOfChapter
    ) {
      this.state.sleepAccumulated += seekDelta;
      this.updateSleepDisplay();
      if (this.state.sleepAccumulated >= this.state.sleepTarget) {
        this.state.sleepTriggered = true;
        this.pause();
        this.clearSleep();
      }
    } else if (this.state.sleepAtEndOfChapter) {
      this.updateSleepDisplay();
    }
    this.recordSeek();
    this.updateMediaPosition();
  }

  seekTo(seconds) {
    if (!this.engine.duration) return;
    const oldTime = this.engine.currentTime;
    const nextTime = Math.max(0, Math.min(seconds, this.engine.duration));
    this.engine.seek(nextTime);
    const seekDelta = nextTime - oldTime;
    if (
      seekDelta > 0 &&
      this.state.sleepTarget > 0 &&
      !this.state.sleepAtEndOfChapter
    ) {
      this.state.sleepAccumulated += seekDelta;
      this.updateSleepDisplay();
      if (this.state.sleepAccumulated >= this.state.sleepTarget) {
        this.state.sleepTriggered = true;
        this.pause();
        this.clearSleep();
      }
    } else if (this.state.sleepAtEndOfChapter) {
      this.updateSleepDisplay();
    }
    this.recordSeek();
    this.updateMediaPosition();
    this.save();
  }

  recordSeek() {
    this.state.lastPosition = this.engine.currentTime;
    this.state.lastManualSeek = Date.now();
  }

  onTimeUpdate() {
    const { duration, currentTime } = this.engine;
    if (!Number.isFinite(duration) || duration <= 0 || !this.state.chapter) {
      return;
    }

    if (!this.state.isDragging) {
      this.updateSeekBar(currentTime, duration);
    }

    const delta =
      currentTime > this.state.lastPosition
        ? currentTime - this.state.lastPosition
        : 0;
    this.state.lastPosition = currentTime;

    this.handleSleepTimer(delta);
    this.updateMediaPosition(currentTime, duration);

    if (this.state.isPlaying) {
      const remaining = duration - currentTime;
      if (
        remaining <= this.constructor.SW_WARMUP_LEAD_SECONDS &&
        this.state.warmedChapterId !== this.state.chapter.id
      ) {
        this.state.warmedChapterId = this.state.chapter.id;
        this.warmServiceWorker();
      }

      this.maybeRefreshUrlsProactively();
      this.save();
    }
  }

  updateSleepTimer(delta) {
    if (this.state.sleepAtEndOfChapter) {
      this.updateSleepDisplay();
      return false;
    }

    if (this.state.sleepTarget <= 0 || !this.state.isPlaying || delta <= 0) {
      return false;
    }

    this.state.sleepAccumulated += delta;
    this.updateSleepDisplay();

    if (this.state.sleepAccumulated >= this.state.sleepTarget) {
      this.state.sleepTriggered = true;
      this.pause();
      this.clearSleep();
      return true;
    }

    return false;
  }

  handleSleepTimer(delta) {
    return this.updateSleepTimer(delta);
  }

  findChapterIndex(id) {
    return this.book.chapters.findIndex((c) => c.id === id);
  }

  onEnded() {
    if (!this.state.chapter) return;

    if (this.state.sleepAtEndOfChapter || this.state.sleepTriggered) {
      this.state.sleepTriggered = false;
      this.pause();
      this.clearSleep();
      return;
    }

    // Account for any tail playback missed while background `timeupdate` was throttled.
    const duration = this.engine.duration;
    if (
      this.state.sleepTarget > 0 &&
      Number.isFinite(duration) &&
      duration > this.state.lastPosition
    ) {
      const sleepTriggered = this.handleSleepTimer(
        duration - this.state.lastPosition,
      );
      this.state.lastPosition = duration;
      if (sleepTriggered) return;
    }

    const nextChapter = this.getNextChapter();
    if (nextChapter) {
      // Unconditionally auto-play the next chapter synchronously on natural track end.
      this.goTo(nextChapter.id, 0, true);
      this.save(true);
    } else {
      this.finish();
    }
  }

  getNextChapter() {
    if (!this.state.chapter) return null;
    const idx = this.findChapterIndex(this.state.chapter.id);
    return idx !== -1 && idx < this.book.chapters.length - 1
      ? this.book.chapters[idx + 1]
      : null;
  }

  finish() {
    if (this.book.is_completed) return;
    this.book.is_completed = true;
    this.pause();
    this.api("complete");
    this.updateCompletionUI();
    this.updateLocalStorageProgress(
      this.state.chapter.id,
      Math.floor((this.engine.duration || 0) * 1000),
    );
  }

  close() {
    this.engine.pause();
    this.save(true);
    window.location.href = "/library";
  }
}

Object.assign(
  AudioPlayer.prototype,
  cacheActions,
  mediaSessionControls,
  progressSync,
  playerUI,
);

if (typeof document !== "undefined") {
  document.addEventListener("DOMContentLoaded", () => {
    new AudioPlayer();
  });
}
