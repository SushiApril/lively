using Lively.Common;
using Lively.Models;
using Lively.UI.Shared.ViewModels;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;

namespace Lively.UI.WinUI.Services;

public sealed record GalleryWallpaperProject(
    string Title,
    string Author,
    string Description,
    Uri ProjectUri,
    Uri DownloadUri,
    int SizeBytes,
    string Sha256,
    string MetadataTitle = null);

public sealed class GalleryWallpaperDownloads(IHttpClientFactory httpClientFactory, LibraryViewModel library)
{
    private static readonly NLog.Logger Logger = NLog.LogManager.GetCurrentClassLogger();
    private readonly SemaphoreSlim importLock = new(1, 1);

    public static IReadOnlyList<GalleryWallpaperProject> Projects { get; } = Array.AsReadOnly<GalleryWallpaperProject>(
    [
        new(
            "AudiOrbits",
            "rocksdanister",
            "Orbiting shapes that react to sound.",
            new Uri("https://github.com/rocksdanister/audiorbits/releases/tag/v1.0.0.0"),
            new Uri("https://github.com/rocksdanister/audiorbits/releases/download/v1.0.0.0/AudiOrbits.zip"),
            1_706_251,
            "d832ed8955c47ebea3190794f96697c4527c5ce84ce63b03b9cb9bd23f305ae4"),
        new(
            "Simple Visualizer",
            "rocksdanister",
            "A minimal audio visualizer with a customizable backdrop.",
            new Uri("https://github.com/rocksdanister/audio-visualizer-wallpaper/releases/tag/v1.0.0.1"),
            new Uri("https://github.com/rocksdanister/audio-visualizer-wallpaper/releases/download/v1.0.0.1/Simple.visualizer.zip"),
            444_439,
            "999b0b3c1c3f60c66ce032751a89898ce13fa22cb37406d36843db4631b24ea5"),
        new(
            "Lively Dots",
            "RealCyGuy",
            "An interactive field of dots that responds to the pointer.",
            new Uri("https://github.com/RealCyGuy/lively-dots/releases/tag/v1.0.1"),
            new Uri("https://github.com/RealCyGuy/lively-dots/releases/download/v1.0.1/lively-dots.zip"),
            403_138,
            "3c528b020cc13295a69a200ad28aace084640f685c5d8800b05d885e121938fa"),
        new(
            "Gradient Ribbons",
            "Berk Ege",
            "Flowing ribbons that react to music, with a clock and media display.",
            new Uri("https://github.com/brkeejp/lively-gradient-ribbons/releases/tag/v1.2.131"),
            new Uri("https://github.com/brkeejp/lively-gradient-ribbons/releases/download/v1.2.131/lively-gradient-ribbons.zip"),
            14_119_022,
            "fe0d0eb7265a6ab01940d0904c854bb82aef679e1de47568446e642ff6198d40",
            "Lively Gradient Ribbons"),
        new(
            "Earth",
            "Victor C. Van Hee",
            "A photorealistic 3D Earth with day and night lighting.",
            new Uri("https://github.com/vvanhee/earth-wallpaper/releases/tag/v1.0"),
            new Uri("https://github.com/vvanhee/earth-wallpaper/releases/download/v1.0/earth-wallpaper-1.0.zip"),
            47_454_624,
            "54161e92b9833cc9afd2c991cc1ffe88c0a11f3b7bf47a1aa84b4d5adb4e3ce3",
            "earth-wallpaper"),
    ]);

    public bool IsInstalled(GalleryWallpaperProject project) => FindInstalled(project) is not null;

    public async Task<LibraryModel> ImportAsync(GalleryWallpaperProject project, CancellationToken cancellationToken = default)
    {
        if (!Projects.Contains(project))
            throw new ArgumentException("Choose a wallpaper from the Gallery catalog.", nameof(project));

        await importLock.WaitAsync(cancellationToken);
        try
        {
            return FindInstalled(project) ?? await DownloadAndImportAsync(project, cancellationToken);
        }
        finally
        {
            importLock.Release();
        }
    }

    private LibraryModel FindInstalled(GalleryWallpaperProject project)
    {
        return library.LibraryItems.FirstOrDefault(item =>
            item.IsReadyToSet && !item.IsDownloading &&
            string.Equals(item.LivelyInfo?.Title ?? item.Title, project.MetadataTitle ?? project.Title, StringComparison.OrdinalIgnoreCase));
    }

    private async Task<LibraryModel> DownloadAndImportAsync(GalleryWallpaperProject project, CancellationToken cancellationToken)
    {
        Directory.CreateDirectory(Constants.CommonPaths.TempDir);
        var zipPath = Path.Combine(Constants.CommonPaths.TempDir, $"gallery-{Guid.NewGuid():N}.zip");
        var zip = new FileStream(zipPath, FileMode.CreateNew, FileAccess.Write, FileShare.None, 64 * 1024, FileOptions.Asynchronous);
        try
        {
            await using (zip)
                await DownloadVerifiedAsync(project, zip, cancellationToken);

            cancellationToken.ThrowIfCancellationRequested();
            return await library.AddWallpaperFile(zipPath, autoSetWallpaper: false)
                ?? throw new InvalidDataException("Lively could not import this wallpaper.");
        }
        finally
        {
            try
            {
                File.Delete(zipPath);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                Logger.Warn(ex, "Could not remove the temporary Gallery download.");
            }
        }
    }

    private async Task DownloadVerifiedAsync(GalleryWallpaperProject project, Stream destination, CancellationToken cancellationToken)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromMinutes(2));
        var downloadToken = timeout.Token;

        using var client = httpClientFactory.CreateClient();
        using var response = await client.GetAsync(project.DownloadUri, HttpCompletionOption.ResponseHeadersRead, downloadToken);
        response.EnsureSuccessStatusCode();
        if (response.RequestMessage?.RequestUri is Uri finalUri && finalUri.Scheme != Uri.UriSchemeHttps)
            throw new InvalidDataException("The wallpaper download must use HTTPS.");

        if (response.Content.Headers.ContentLength is long length && length != project.SizeBytes)
            throw new InvalidDataException("The wallpaper download has an unexpected size.");

        await using var content = await response.Content.ReadAsStreamAsync(downloadToken);
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer = new byte[64 * 1024];
        var total = 0;
        while (true)
        {
            var read = await content.ReadAsync(buffer.AsMemory(), downloadToken);
            if (read == 0)
                break;
            if (read > project.SizeBytes - total)
                throw new InvalidDataException("The wallpaper download exceeds its expected size.");

            hash.AppendData(buffer, 0, read);
            await destination.WriteAsync(buffer.AsMemory(0, read), downloadToken);
            total += read;
        }

        if (total != project.SizeBytes ||
            !string.Equals(Convert.ToHexString(hash.GetHashAndReset()), project.Sha256, StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidDataException("The wallpaper download did not pass verification.");
        }
    }
}
