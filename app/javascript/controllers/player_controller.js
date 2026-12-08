import { Controller } from '@hotwired/stimulus'
import { Turbo } from '@hotwired/turbo-rails'

// Seconds from the track start within which "previous" means "previous track";
// past it, "previous" restarts the current one (YouTube / Spotify behavior).
const RESTART_THRESHOLD_SECONDS = 3

// Every audio element a player controller has connected in this document.
// A Turbo visit can detach the old player before the new one connects, and a
// media element keeps playing after it leaves the DOM — that is audible as a
// second copy of the track layered over the player. The registry makes sure a
// stale element can always be paused, even when it is no longer reachable
// through document.querySelectorAll.
const playerAudios = new Set()
let activeAudio = null

export default class extends Controller {
    static targets = ["audio", "playPause", "seekSlider", "volumeSlider", "currentTime", "duration", "artistTitle", "trackTitle", "mute", "releaseLink", "progress", "autoplayHint", "loading", "bufferPercent"];

    initialize() {
        this.currentTrackId = null;
        this._handledSharedMarker = null;
        this._autoplayFallbackArmed = false;
        this._tabId = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
        this._lastPlayAt = 0;
        this._channel = null;
        this._audioObserver = null;
        this._loadingTimer = null;
        this._playRequested = false;
        this._onTimeUpdate = this.updateTime.bind(this);
        this._onLoadedMetadata = this.updateDuration.bind(this);
        this._onEnded = this.nextTrack.bind(this);
        this._onPlayTrack = this.playTrack.bind(this);
        this._onTurboLoad = this.playSharedTrack.bind(this);
        this._onPlay = this.handlePlay.bind(this);
        this._onPause = this.handlePause.bind(this);
        this._onAnyPlay = this.pauseOtherAudio.bind(this);
        this._onLoadStart = this.handleLoadStart.bind(this);
        this._onWaiting = this.beginLoading.bind(this);
        this._onStalled = this.beginLoading.bind(this);
        this._onSeeking = this.beginLoading.bind(this);
        this._onCanPlay = this.endLoading.bind(this);
        this._onProgress = this.updateBuffered.bind(this);
        this._onError = this.handleAudioError.bind(this);
    }

    updatePlaySign(newTrackId) {
        if (this.currentTrackId) {
            document.querySelectorAll(`.play-sign[data-track-id="${this.currentTrackId}"]`)
                .forEach(sign => sign.classList.remove('active'));
        }

        document.querySelectorAll(`.play-sign[data-track-id="${newTrackId}"]`)
            .forEach(sign => sign.classList.add('active'));
        this.currentTrackId = newTrackId;
        // Keep the server-rendered attribute in sync: the permanent player is
        // preserved across Turbo visits and a reconnect must not read a stale
        // track id from the original page.
        if (newTrackId) {
            this.element.dataset.currentTrackId = newTrackId;
        } else {
            delete this.element.dataset.currentTrackId;
        }
    }
    connect() {
        if (!this.hasAudioTarget) return;

        playerAudios.add(this.audioTarget);
        activeAudio = this.audioTarget;

        this.currentTrackId = this.element.dataset.currentTrackId || null;
        if (this.currentTrackId) this.updatePlaySign(this.currentTrackId);

        this.audioTarget.addEventListener("timeupdate", this._onTimeUpdate);
        this.audioTarget.addEventListener("loadedmetadata", this._onLoadedMetadata);
        this.audioTarget.addEventListener("ended", this._onEnded);
        // Buffering feedback: a slow connection has no visual state until the
        // first bytes arrive, so the player shows a spinner (and the buffered
        // percentage once the duration is known) instead of looking idle.
        this.audioTarget.addEventListener("loadstart", this._onLoadStart);
        this.audioTarget.addEventListener("waiting", this._onWaiting);
        this.audioTarget.addEventListener("stalled", this._onStalled);
        this.audioTarget.addEventListener("seeking", this._onSeeking);
        this.audioTarget.addEventListener("canplay", this._onCanPlay);
        this.audioTarget.addEventListener("progress", this._onProgress);
        this.audioTarget.addEventListener("error", this._onError);
        // The UI follows the audio element itself instead of the outcome of a
        // play() promise: playback can start from the shared-link marker before
        // the controller finishes connecting, and overlapping play() calls
        // resolve/reject in an unpredictable order.
        this.audioTarget.addEventListener("play", this._onPlay);
        this.audioTarget.addEventListener("pause", this._onPause);
        // Media events don't bubble, but they can be observed in the capture
        // phase. A stray element (a cached copy of the page, for example) is
        // silenced instead of being allowed to play over the real player.
        document.addEventListener("play", this._onAnyPlay, true);
        this.connectPlayerChannel();
        this.observeStrayAudio();
        // Only one audio element in this document may ever be audible. A
        // duplicated player (for example a cached snapshot of the previous
        // page) must not keep playing behind the permanent one, even when its
        // own "play" event fired before this controller connected.
        this.pauseAllAudioExcept(this.audioTarget);
        // Playback can already be running when the permanent player reconnects
        // after a Turbo visit. That "play" event is then missed, so the other
        // tabs are never told to stop. Treat running playback as a normal play
        // event, and pause any stale audio element in the same document.
        if (!this.audioTarget.paused) {
            this.handlePlay();
            this.pauseAllAudioExcept(this.audioTarget);
        }

        document.querySelectorAll('.play-track')
            .forEach(button => button.addEventListener('click', this._onPlayTrack));

        document.addEventListener('turbo:load', this._onTurboLoad);
        this.playSharedTrack();
    }

    disconnect() {
        this.disarmAutoplayFallback();
        this.endLoading();
        this.disconnectPlayerChannel();
        this.unobserveStrayAudio();
        document.removeEventListener("play", this._onAnyPlay, true);
        this.scheduleStaleAudioCleanup();

        if (this.hasAudioTarget) {
            this.audioTarget.removeEventListener("timeupdate", this._onTimeUpdate);
            this.audioTarget.removeEventListener("loadedmetadata", this._onLoadedMetadata);
            this.audioTarget.removeEventListener("ended", this._onEnded);
            this.audioTarget.removeEventListener("loadstart", this._onLoadStart);
            this.audioTarget.removeEventListener("waiting", this._onWaiting);
            this.audioTarget.removeEventListener("stalled", this._onStalled);
            this.audioTarget.removeEventListener("seeking", this._onSeeking);
            this.audioTarget.removeEventListener("canplay", this._onCanPlay);
            this.audioTarget.removeEventListener("progress", this._onProgress);
            this.audioTarget.removeEventListener("error", this._onError);
            this.audioTarget.removeEventListener("play", this._onPlay);
            this.audioTarget.removeEventListener("pause", this._onPause);
        }

        document.querySelectorAll('.play-track')
            .forEach(button => button.removeEventListener('click', this._onPlayTrack));

        document.removeEventListener('turbo:load', this._onTurboLoad);
    }

    async playTrack(event) {
        event.preventDefault();
        const trackId = event.currentTarget.getAttribute('data-track-id');
        if (trackId) await this.loadTrackData(trackId);
    }

    // A track link opens its release page with a data-autoplay-track-id
    // marker. On a full page load the marker is already in the DOM and the
    // server-rendered audio is the right track, so playback starts without
    // waiting for the JSON round trip. On Turbo navigation the permanent
    // player still holds the previous track, so the marker's audio source is
    // swapped in synchronously; the JSON is fetched afterwards only to record
    // the play and sync the session. The marker node itself is the guard, so
    // the initial connect + load pair does not start the same track twice.
    playSharedTrack() {
        const marker = document.querySelector('[data-autoplay-track-id]');
        if (!marker) {
            this.disarmAutoplayFallback();
            return;
        }
        if (marker === this._handledSharedMarker) return;

        this._handledSharedMarker = marker;
        this.disarmAutoplayFallback();
        const trackId = marker.getAttribute('data-autoplay-track-id');
        if (!trackId) return;

        const dbId = marker.getAttribute('data-autoplay-id');
        const src = marker.getAttribute('data-autoplay-src');

        // Returning to the same shared page from Turbo's cache (or a history
        // restore) recreates the marker while the permanent player is still
        // playing that track. Restarting it here would layer a second playback
        // on top of the first, so an already-running shared track is left
        // alone and its play is not recorded twice.
        if (this.hasAudioTarget && dbId && !this.audioTarget.paused &&
            this.sameTrack(this.currentTrackId, dbId)) {
            return;
        }

        // The permanent player survives Turbo navigation, so after a visit it
        // still holds the previously played track. Swap in the shared track
        // from the marker before touching the network: waiting for the JSON
        // response can lose the navigation's user activation and with it the
        // permission to start audio.
        if (this.hasAudioTarget && src && dbId && !this.sameTrack(this.currentTrackId, dbId)) {
            this.applySharedTrack(marker, dbId, src);
        }

        this.startPlayback({ armOnBlock: true });
        // Still fetch the JSON: it records the play and keeps the session in
        // sync. updateAudioSource will not reset an already playing source.
        this.loadTrackData(trackId, { autoplay: true });
    }

    applySharedTrack(marker, dbId, src) {
        this.audioTarget.src = src;
        this.audioTarget.currentTime = 0;

        if (this.hasSeekSliderTarget) this.seekSliderTarget.value = 0;
        if (this.hasCurrentTimeTarget) this.currentTimeTarget.textContent = '0:00';
        if (this.hasDurationTarget) this.durationTarget.textContent = '0:00';

        if (this.hasArtistTitleTarget) {
            this.artistTitleTargets.forEach(el => el.textContent = marker.getAttribute('data-autoplay-artist') || '');
        }
        if (this.hasTrackTitleTarget) {
            this.trackTitleTargets.forEach(el => el.textContent = marker.getAttribute('data-autoplay-title') || '');
        }
        if (this.hasReleaseLinkTarget) {
            const releaseUrl = marker.getAttribute('data-autoplay-release-url');
            if (releaseUrl) this.releaseLinkTarget.setAttribute('data-release-url', releaseUrl);
        }

        if (dbId) this.updatePlaySign(dbId);
    }

    async loadTrackData(trackId, { autoplay = false } = {}) {
        try {
            const response = await fetch(`/player/${trackId}`);
            const data = await response.json();
            if (data.track?.data_src) {
                this.updateAudioSource(data.track, { autoplay });
            }
        } catch (error) {
            console.error('Error loading track data:', error);
        }
    }

    updateAudioSource({ data_src, artist, title, id, release_url }, { autoplay = false } = {}) {
        if (!this.hasAudioTarget) return;

        // A shared link already has this exact track in the audio element.
        // Assigning the same src again would restart it after the JSON
        // response, so only reset when it is a different track — and during a
        // shared-link autoplay never reset the source we already started,
        // even if the signed URL differs by a query parameter.
        const sameTrack = this.sameTrack(this.currentTrackId, id);
        const sourceChanged = this.audioTarget.getAttribute('src') !== data_src;
        if (!sameTrack || (sourceChanged && !autoplay)) {
            this.audioTarget.src = data_src;
            this.audioTarget.currentTime = 0;
            if (this.hasSeekSliderTarget) this.seekSliderTarget.value = 0;
            if (this.hasCurrentTimeTarget) this.currentTimeTarget.textContent = '0:00';
            if (this.hasDurationTarget) this.durationTarget.textContent = '0:00';
        }

        this.startPlayback({ armOnBlock: autoplay });

        if (this.hasArtistTitleTarget) {
            this.artistTitleTargets.forEach(el => el.textContent = artist || '');
        }
        if (this.hasTrackTitleTarget) {
            this.trackTitleTargets.forEach(el => el.textContent = title || '');
        }

        // The "now playing" link must follow the track's release, not the
        // page we happen to be on (release URLs use short codes, not ids).
        if (this.hasReleaseLinkTarget && release_url) {
            this.releaseLinkTarget.setAttribute('data-release-url', release_url);
        }

        this.updatePlaySign(id);
    }

    sameTrack(first, second) {
        return first != null && second != null && String(first) === String(second);
    }

    startPlayback({ armOnBlock = false } = {}) {
        if (!this.hasAudioTarget) return;

        this._playRequested = true;
        if (this.audioTarget.paused) this.beginLoading();
        const promise = this.audioTarget.play();
        if (!promise || typeof promise.then !== 'function') {
            this.endLoading();
            this.setPlayingUi();
            this.disarmAutoplayFallback();
            return;
        }

        promise.then(() => {
            this.endLoading();
            this.setPlayingUi();
            this.disarmAutoplayFallback();
        }).catch(error => {
            // An AbortError only means a newer play() call took over; the
            // "play" event decides the UI in that case.
            if (error.name === 'AbortError') return;

            // NotAllowedError is the browser's autoplay policy, not a broken
            // file. Keep the track loaded at 0:00 and start it on the next
            // click/key press instead of silently showing a pause icon.
            if (error.name !== 'NotAllowedError') {
                console.error('Error playing audio:', error);
            }
            this.endLoading();
            this.setPausedUi();
            if (armOnBlock) this.armAutoplayFallback();
        });
    }

    handlePlay() {
        this._playRequested = false;
        this.endLoading();
        this.setPlayingUi();
        this.disarmAutoplayFallback();
        this._lastPlayAt = Date.now();
        this.notifyOtherTabs();
    }

    handlePause() {
        this._playRequested = false;
        this.endLoading();
        this.setPausedUi();
    }

    // A `loadstart` can come from a plain metadata preload on page load. Only
    // show the spinner for it when the listener actually asked for playback.
    handleLoadStart() {
        if (this._playRequested) this.beginLoading();
    }

    // A first look at the progress bar on a slow connection otherwise shows
    // only "0:00 / 0:00" and no sign of network activity. The spinner is
    // delayed slightly so cached tracks, which start almost instantly, do not
    // flash it on every play/pause.
    beginLoading() {
        if (!this.hasLoadingTarget || !this.hasAudioTarget) return;
        if (this._loadingTimer || !this.loadingTarget.hidden) return;

        this._loadingTimer = setTimeout(() => {
            this._loadingTimer = null;
            if (!this.hasLoadingTarget) return;

            this.loadingTarget.hidden = false;
            this.updateBuffered();
        }, 250);
    }

    endLoading() {
        if (this._loadingTimer) {
            clearTimeout(this._loadingTimer);
            this._loadingTimer = null;
        }
        if (this.hasLoadingTarget) this.loadingTarget.hidden = true;
        if (this.hasBufferPercentTarget) this.bufferPercentTarget.textContent = '';
    }

    updateBuffered() {
        if (!this.hasAudioTarget || !this.hasBufferPercentTarget) return;

        const duration = this.audioTarget.duration;
        const buffered = this.audioTarget.buffered;
        if (!Number.isFinite(duration) || duration <= 0 || buffered.length === 0) {
            this.bufferPercentTarget.textContent = '';
            return;
        }

        const bufferedEnd = buffered.end(buffered.length - 1);
        const percent = Math.min(100, Math.round((bufferedEnd / duration) * 100));
        this.bufferPercentTarget.textContent = `${percent}%`;
    }

    handleAudioError() {
        this.endLoading();
        console.error('Error loading audio:', this.audioTarget.error);
    }

    // Two tabs playing at once are impossible to distinguish from a bug when
    // a shared link opens in a new tab while the old one is still playing.
    // The tab that started playback last wins; all others pause.
    notifyOtherTabs() {
        if (!this._channel) return;

        this._channel.postMessage({
            type: 'play',
            tab: this._tabId,
            at: this._lastPlayAt
        });
    }

    connectPlayerChannel() {
        if (this._channel || typeof BroadcastChannel === 'undefined') return;

        this._channel = new BroadcastChannel('musician-cms-player');
        this._channel.onmessage = event => {
            const message = event.data;
            if (!message || message.type !== 'play' || message.tab === this._tabId) return;
            if (!this.hasAudioTarget || this.audioTarget.paused) return;
            if (!this.messageWins(message)) return;

            this.audioTarget.pause();
        };
    }

    disconnectPlayerChannel() {
        if (!this._channel) return;

        this._channel.close();
        this._channel = null;
    }

    // True when the other tab started playback more recently than this one.
    // The tab id is a stable tie-break for two tabs that start in the same
    // millisecond.
    messageWins(message) {
        if (message.at !== this._lastPlayAt) return message.at > this._lastPlayAt;

        return message.tab > this._tabId;
    }

    pauseOtherAudio(event) {
        // Only the controller's own element is legitimate. If a stray audio
        // element starts (a cached copy of the page, for example), silence it
        // instead of applying the cross-tab "latest wins" rule: that rule would
        // pause the real player and leave the stray copy audible.
        if (event.target === this.audioTarget) {
            this.pauseAllAudioExcept(this.audioTarget);
        } else {
            event.target.pause();
        }
    }

    // A permanent player is disconnected and reconnected during a Turbo render,
    // so pausing in disconnect() would stop playback on every navigation. Only
    // a player that is still detached (or was replaced by a newer one) on the
    // next task is stale: its media element would otherwise keep playing as a
    // second layer even though it is no longer in the document.
    scheduleStaleAudioCleanup() {
        if (!this.hasAudioTarget) return;

        const audio = this.audioTarget;
        setTimeout(() => {
            if (audio === activeAudio && audio.isConnected) return;

            audio.pause();
            playerAudios.delete(audio);
        }, 0);
    }

    // Watch the document for a second audio element. Turbo renders the new
    // page before swapping in permanent elements, so a server-rendered player
    // is briefly attached next to the old one; if that copy starts playing it
    // must be silenced immediately.
    observeStrayAudio() {
        if (this._audioObserver || typeof MutationObserver === 'undefined') return;

        this._audioObserver = new MutationObserver(mutations => {
            for (const mutation of mutations) {
                for (const node of mutation.addedNodes) {
                    if (node.nodeType !== 1) continue;

                    const audios = node.nodeName === 'AUDIO'
                        ? [node]
                        : Array.from(node.querySelectorAll?.('audio') || []);
                    if (audios.some(audio => audio !== this.audioTarget)) {
                        this.pauseAllAudioExcept(this.audioTarget);
                        return;
                    }
                }
            }
        });
        this._audioObserver.observe(document.documentElement, { childList: true, subtree: true });
    }

    unobserveStrayAudio() {
        if (!this._audioObserver) return;

        this._audioObserver.disconnect();
        this._audioObserver = null;
    }

    pauseAllAudioExcept(keep) {
        const audios = new Set([...document.querySelectorAll('audio'), ...playerAudios]);
        audios.forEach(audio => {
            if (audio !== keep && !audio.paused) audio.pause();
        });
    }

    setPlayingUi() {
        if (this.hasPlayPauseTarget) {
            this.playPauseTarget.innerHTML = '<i class="fas fa-pause"></i>';
        }
    }

    setPausedUi() {
        if (this.hasPlayPauseTarget) {
            this.playPauseTarget.innerHTML = '<i class="fas fa-play"></i>';
        }
    }

    armAutoplayFallback() {
        if (this._autoplayFallbackArmed) return;

        this._autoplayFallbackArmed = true;
        this._onFirstInteraction = this.resumeAfterGesture.bind(this);
        // Listen on click (bubble), not pointerdown: the player's own play
        // button must run first, otherwise resuming here and then toggling
        // there would start and immediately pause the track.
        ['click', 'keydown'].forEach(eventName => {
            document.addEventListener(eventName, this._onFirstInteraction);
        });
        if (this.hasAutoplayHintTarget) this.autoplayHintTarget.hidden = false;
    }

    disarmAutoplayFallback() {
        if (!this._autoplayFallbackArmed) return;

        this._autoplayFallbackArmed = false;
        ['click', 'keydown'].forEach(eventName => {
            document.removeEventListener(eventName, this._onFirstInteraction);
        });
        if (this.hasAutoplayHintTarget) this.autoplayHintTarget.hidden = true;
    }

    resumeAfterGesture(event) {
        // Player controls, track links and share buttons handle their own
        // clicks; resuming the current track here would race with them (a track
        // link would briefly start the previous track before its own loads).
        const target = event?.target;
        if (target instanceof Element &&
            target.closest('#player button, #player input, .play-track, .track-share')) return;

        this.disarmAutoplayFallback();
        if (this.hasAudioTarget && this.audioTarget.paused) {
            this.startPlayback();
        }
    }

    async nextTrack(event) {
        if (event) event.preventDefault();

        try {
            const response = await fetch('/player/next_track', {
                method: 'GET',
                headers: {
                    'Accept': 'application/json'
                }
            });
            const data = await response.json();
            if (data.track?.data_src) {
                this.updateAudioSource(data.track);
            }
        } catch (error) {
            console.error('Error fetching next track:', error);
        }
    }

    async previousTrack(event) {
        if (event) event.preventDefault();

        // Standard player behavior: restart the current track first,
        // and only skip to the previous one when already near its start.
        if (this.hasAudioTarget && this.audioTarget.currentTime > RESTART_THRESHOLD_SECONDS) {
            this.audioTarget.currentTime = 0;
            return;
        }

        try {
            const response = await fetch('/player/previous_track', {
                method: 'GET',
                headers: {
                    'Accept': 'application/json'
                }
            });
            const data = await response.json();
            if (data.track?.data_src) {
                this.updateAudioSource(data.track);
            }
        } catch (error) {
            console.error('Error fetching previous track:', error);
        }
    }

    togglePlayPause() {
        if (!this.hasAudioTarget) return;

        if (this.audioTarget.paused) {
            this.startPlayback();
        } else {
            this.audioTarget.pause();
            this.setPausedUi();
        }
    }

    seek() {
        if (this.hasAudioTarget && this.hasSeekSliderTarget) {
            this.audioTarget.currentTime = this.audioTarget.duration * (this.seekSliderTarget.value / 100);
        }
    }

    adjustVolume() {
        if (this.hasAudioTarget && this.hasVolumeSliderTarget) {
            this.audioTarget.volume = this.volumeSliderTarget.value / 100;
        }
    }

    muteUnmute() {
        if (!this.hasAudioTarget || !this.hasMuteTarget || !this.hasVolumeSliderTarget) return;

        this.audioTarget.muted = !this.audioTarget.muted;
        if (this.audioTarget.muted) {
            this.muteTarget.innerHTML = '<i class="fas fa-volume-mute"></i>';
            this.volumeSliderTarget.value = 0;
        } else {
            this.muteTarget.innerHTML = '<i class="fas fa-volume-up"></i>';
            this.volumeSliderTarget.value = this.audioTarget.volume * 100;
        }
    }

    updateTime() {
        if (!this.hasAudioTarget || !this.hasSeekSliderTarget || !this.hasCurrentTimeTarget) return;

        const currentTime = this.audioTarget.currentTime;
        const duration = this.audioTarget.duration;
        // Until the metadata loads duration is NaN; writing NaN into a range
        // input makes the browser snap the thumb back to the middle.
        if (!Number.isFinite(duration) || duration <= 0) {
            this.seekSliderTarget.value = 0;
            this.currentTimeTarget.textContent = this.formatTime(currentTime || 0);
            return;
        }
        this.seekSliderTarget.value = (currentTime / duration) * 100;
        this.currentTimeTarget.textContent = this.formatTime(currentTime);
    }

    updateDuration() {
        if (this.hasDurationTarget) {
            this.durationTarget.textContent = this.formatTime(this.audioTarget.duration);
        }
        this.updateBuffered();
    }

    formatTime(seconds) {
        const minutes = Math.floor(seconds / 60);
        const secs = Math.floor(seconds % 60);
        return `${minutes}:${secs < 10 ? "0" : ""}${secs}`;
    }

    navigateToRelease(event) {
        const releaseUrl = event.currentTarget.getAttribute('data-release-url');
        if (releaseUrl) Turbo.visit(releaseUrl);
    }
}