using System;

namespace Lively.Core.Suspend;

public partial class Playback
{
    private sealed class PlaybackDeferrer : IDisposable
    {
        private readonly Playback playback;
        private bool disposed;

        public PlaybackDeferrer(Playback playback)
        {
            this.playback = playback;

            playback.playbackDeferrals++;
            playback.dispatcherTimer.Stop();
            playback.PlayWallpapers();
        }

        public void Dispose()
        {
            if (disposed)
                return;

            disposed = true;
            playback.playbackDeferrals--;
            playback.RefreshWallpaperMonitoring();
        }
    }
}
