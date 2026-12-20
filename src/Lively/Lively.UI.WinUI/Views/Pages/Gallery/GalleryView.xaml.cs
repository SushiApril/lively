using Lively.Common;
using Lively.Common.Helpers;
using Lively.Common.Services;
using Lively.UI.WinUI.Services;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Navigation;
using Microsoft.Web.WebView2.Core;
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace Lively.UI.WinUI.Views.Pages.Gallery
{
    public sealed partial class GalleryView : Page
    {
        private static readonly NLog.Logger Logger = NLog.LogManager.GetCurrentClassLogger();
        private readonly IResourceService resources = App.Services.GetRequiredService<IResourceService>();
        private WebView2 catalogView;
        private CancellationTokenSource importCancellation;
        private bool isActive;

        public Uri CatalogUri { get; } = new("https://livelywallpaper.net/wallpapers/");
        public IReadOnlyList<GalleryWallpaperProject> Projects => GalleryWallpaperDownloads.Projects;

        public GalleryView()
        {
            InitializeComponent();
        }

        protected override async void OnNavigatedTo(NavigationEventArgs e)
        {
            base.OnNavigatedTo(e);
            isActive = true;
            await UpdateCatalogAsync();
        }

        protected override void OnNavigatedFrom(NavigationEventArgs e)
        {
            isActive = false;
            CloseCatalog();
            importCancellation?.Cancel();
            base.OnNavigatedFrom(e);
        }

        private async void GalleryTabs_SelectionChanged(object sender, SelectionChangedEventArgs e)
        {
            if (isActive)
                await UpdateCatalogAsync();
        }

        private async Task UpdateCatalogAsync()
        {
            if (GalleryTabs.SelectedIndex != 0)
            {
                CloseCatalog();
                return;
            }
            if (catalogView is not null)
                return;

            var view = new WebView2();
            catalogView = view;
            CatalogError.IsOpen = false;
            CatalogLoading.IsActive = true;
            WebHost.Children.Insert(0, view);

            try
            {
                var temp = PackageUtil.ValidateAndResolvePath(Constants.CommonPaths.TempWebView2Dir);
                var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null, Path.Combine(temp, "Gallery"), null);
                if (catalogView != view)
                    return;

                await view.EnsureCoreWebView2Async(environment);
                if (catalogView != view)
                    return;

                var browser = view.CoreWebView2;
                browser.Settings.AreHostObjectsAllowed = false;
                browser.Settings.IsWebMessageEnabled = false;
                browser.NavigationStarting += CatalogNavigationStarting;
                browser.NewWindowRequested += CatalogNewWindowRequested;
                browser.PermissionRequested += (_, args) => args.State = CoreWebView2PermissionState.Deny;
                view.NavigationCompleted += CatalogNavigationCompleted;
                browser.Navigate(CatalogUri.AbsoluteUri);
            }
            catch (Exception ex) when (catalogView != view)
            {
                Logger.Debug(ex, "Online catalog closed while initializing.");
            }
            catch (Exception ex)
            {
                Logger.Warn(ex, "Could not initialize the online catalog.");
                CloseCatalog();
                CatalogError.IsOpen = true;
            }
        }

        private void CloseCatalog()
        {
            if (catalogView is not { } view)
                return;

            catalogView = null;
            CatalogBack.IsEnabled = false;
            CatalogLoading.IsActive = false;
            WebHost.Children.Remove(view);
            view.Close();
        }

        private bool IsCatalogPage(Uri destination)
        {
            return destination is not null &&
                destination.Host.Equals(CatalogUri.Host, StringComparison.OrdinalIgnoreCase) &&
                (destination.AbsolutePath.Equals("/wallpapers", StringComparison.OrdinalIgnoreCase) ||
                 destination.AbsolutePath.StartsWith(CatalogUri.AbsolutePath, StringComparison.OrdinalIgnoreCase) ||
                 destination.AbsolutePath.StartsWith("/categories/", StringComparison.OrdinalIgnoreCase));
        }

        private static Uri GetHttpsUri(string address)
        {
            return Uri.TryCreate(address, UriKind.Absolute, out var uri) &&
                uri.Scheme == Uri.UriSchemeHttps && uri.IsDefaultPort && string.IsNullOrEmpty(uri.UserInfo) ? uri : null;
        }

        private void CatalogNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs e)
        {
            var destination = GetHttpsUri(e.Uri);
            if (IsCatalogPage(destination))
            {
                CatalogLoading.IsActive = true;
                CatalogError.IsOpen = false;
                return;
            }

            e.Cancel = true;
            if (destination is not null && e.IsUserInitiated)
                LinkUtil.OpenBrowser(destination.AbsoluteUri);
        }

        private void CatalogNewWindowRequested(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs e)
        {
            e.Handled = true;
            var destination = GetHttpsUri(e.Uri);
            if (e.IsUserInitiated && destination is not null)
            {
                if (IsCatalogPage(destination))
                    sender.Navigate(destination.AbsoluteUri);
                else
                    LinkUtil.OpenBrowser(destination.AbsoluteUri);
            }
        }

        private void CatalogNavigationCompleted(WebView2 sender, CoreWebView2NavigationCompletedEventArgs e)
        {
            if (catalogView != sender)
                return;

            CatalogLoading.IsActive = false;
            CatalogBack.IsEnabled = sender.CanGoBack;
            CatalogError.IsOpen = !e.IsSuccess && e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled;
        }

        private void CatalogBack_Click(object sender, RoutedEventArgs e)
        {
            if (catalogView?.CanGoBack == true)
                catalogView.GoBack();
        }

        private async void ImportProject_Click(object sender, RoutedEventArgs e)
        {
            if (importCancellation is not null || sender is not Button { Tag: GalleryWallpaperProject project })
                return;

            var downloads = App.Services.GetRequiredService<GalleryWallpaperDownloads>();
            if (downloads.IsInstalled(project))
            {
                ShowImportStatus(InfoBarSeverity.Informational, "GalleryAlreadyImported", project.Title);
                return;
            }

            using var cancellation = new CancellationTokenSource();
            importCancellation = cancellation;
            ProjectsList.IsEnabled = false;
            ShowImportStatus(InfoBarSeverity.Informational, "GalleryImportProgress", project.Title);

            try
            {
                var wallpaper = await downloads.ImportAsync(project, cancellation.Token);
                if (wallpaper is null)
                    throw new InvalidOperationException("The library did not import the wallpaper.");

                ShowImportStatus(InfoBarSeverity.Success, "GalleryImportSucceeded", project.Title);
            }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested)
            {
                ImportStatus.IsOpen = false;
            }
            catch (Exception ex)
            {
                Logger.Warn(ex, "Could not import a gallery wallpaper.");
                ShowImportStatus(InfoBarSeverity.Error, "GalleryImportFailed", project.Title);
            }
            finally
            {
                importCancellation = null;
                ProjectsList.IsEnabled = true;
            }
        }

        private void ShowImportStatus(InfoBarSeverity severity, string resourceName, string projectTitle)
        {
            ImportStatus.Severity = severity;
            ImportStatus.Message = string.Format(resources.GetString(resourceName), projectTitle);
            ImportStatus.IsOpen = true;
        }
    }
}
