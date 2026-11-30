using System.Runtime.InteropServices;
using System.Text;

namespace LanLine.App;

/// <summary>
/// Running from the Microsoft Store package (MSIX, beta.12)? The same Lan-Line.exe ships in the installer and in the
/// package; inside the package Windows gives it an identity, and a few things move into the package manifest: the
/// lanline: link handler, the notification identity, opening at sign-in (a startup task) and updates (the Store does
/// them). Outside a package everything works as before.
/// </summary>
static class StorePackage
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetCurrentPackageFamilyName(ref int length, StringBuilder? name);

    const int InsufficientBuffer = 122;   // APPMODEL_ERROR_NO_PACKAGE (15700) when not packaged

    /// <summary>The package family name, or null when Lan-Line isn't running from a package.</summary>
    public static readonly string? FamilyName = Read();

    public static bool IsPackaged => FamilyName != null;

    /// <summary>The app's AppUserModelID inside the package (Application Id="App" in the manifest).</summary>
    public static string Aumid => $"{FamilyName}!App";

    static string? Read()
    {
        try
        {
            int len = 0;
            if (GetCurrentPackageFamilyName(ref len, null) != InsufficientBuffer || len <= 0) return null;
            var sb = new StringBuilder(len);
            return GetCurrentPackageFamilyName(ref len, sb) == 0 ? sb.ToString() : null;
        }
        catch (Exception) { return null; }   // EntryPointNotFound before Windows 8: never packaged
    }
}
