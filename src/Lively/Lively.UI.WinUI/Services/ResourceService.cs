using Lively.Common.Services;
using Lively.Models.Enums;
using Microsoft.Windows.ApplicationModel.Resources;
using Microsoft.Windows.Globalization;
using System;
using System.Globalization;
using System.IO;

namespace Lively.UI.WinUI.Services
{
    public class ResourceService : IResourceService
    {
        public event EventHandler<string> CultureChanged;
        private readonly ResourceManager resourceManager;
        private readonly ResourceMap resources;
        private ResourceContext resourceContext;
        private string resourceLanguage;

        public ResourceService()
        {
            var appPri = Path.Combine(AppContext.BaseDirectory, "Lively.UI.WinUI.pri");
            resourceManager = File.Exists(appPri) ? new ResourceManager(appPri) : new ResourceManager();
            resources = resourceManager.MainResourceMap.GetSubtree("Resources");
            resourceContext = resourceManager.CreateResourceContext();
        }

        public string GetString(string resource)
        {
            return resources.TryGetValue(resource, resourceContext)?.ValueAsString ?? string.Empty;
        }

        public string GetString(WallpaperType type)
        {
            return type switch
            {
                WallpaperType.app => GetString("TextApplication"),
                WallpaperType.unity => "Unity",
                WallpaperType.godot => "Godot",
                WallpaperType.unityaudio => "Unity",
                WallpaperType.bizhawk => "Bizhawk",
                WallpaperType.web => GetString("Website/Header"),
                WallpaperType.webaudio => GetString("AudioGroup/Header"),
                WallpaperType.url => GetString("Website/Header"),
                WallpaperType.video => GetString("TextVideo"),
                WallpaperType.gif => "Gif",
                WallpaperType.videostream => GetString("TextWebStream"),
                WallpaperType.picture => GetString("TextPicture"),
                //WallpaperType.heic => "HEIC",
                _ => GetString("TextError"),
            };
        }

        public void SetCulture(string name)
        {
            CultureInfo culture;
            try
            {
                culture = string.IsNullOrEmpty(name) ?
                    CultureInfo.CurrentUICulture : new CultureInfo(name);
            }
            catch
            {
                // Invalid culture, just keep using system default.
                return;
            }

            if (string.Equals(culture.Name, resourceLanguage, StringComparison.OrdinalIgnoreCase))
                return;

            // WinUI uses the application language for XAML resources. String lookups
            // use their own context so they follow a language change immediately.
            if (!string.IsNullOrEmpty(culture.Name) &&
                !string.Equals(culture.Name, ApplicationLanguages.PrimaryLanguageOverride, StringComparison.OrdinalIgnoreCase))
            {
                ApplicationLanguages.PrimaryLanguageOverride = culture.Name;
            }

            var context = resourceManager.CreateResourceContext();
            if (!string.IsNullOrEmpty(culture.Name))
                context.QualifierValues["Language"] = culture.Name;

            resourceContext = context;
            resourceLanguage = culture.Name;
            CultureChanged?.Invoke(this, culture.Name);
        }

        public void SetSystemDefaultCulture()
        {
            SetCulture(string.Empty);
        }
    }
}
