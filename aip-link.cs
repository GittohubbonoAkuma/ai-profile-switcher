// aip-link: tiny claude:// link router for aip.
// Set your browser to open claude:// links with this program.
// If "aip login <name>" is pending, the link goes to that account's window;
// otherwise it goes to the normal Claude app, exactly as before.
using System;
using System.Diagnostics;
using System.IO;

class AipLink {
  static void Main(string[] args) {
    if (args.Length == 0) return;
    string link = args[0];
    if (!link.StartsWith("claude://", StringComparison.OrdinalIgnoreCase)) return;
    string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".aip");
    string script = Path.Combine(root, "bin", "aip.ps1");
    var psi = new ProcessStartInfo("powershell.exe",
      "-NoProfile -WindowStyle Hidden -File \"" + script + "\" route \"" + link.Replace("\"", "") + "\"");
    psi.UseShellExecute = false;
    psi.CreateNoWindow = true;
    Process.Start(psi);
  }
}
