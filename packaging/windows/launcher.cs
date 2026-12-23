// Opens Neovim IDE from the folder of this program. It does the same as linux/neovim-ide.
//   neovim-ide.exe            reopens the last project, or the welcome screen
//   neovim-ide.exe FOLDER     opens the project
//   neovim-ide.exe FILE...    opens the files, from the Git root of the first one if there is one
// Compiled with the C# compiler that every Windows has: only the C# 5 language.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows.Forms;

static class Launcher
{
    const string Start =
        "-- Neovim IDE starts from this line. Keep it.\n" +
        "dofile(vim.env.NEOVIM_IDE_HOME .. \"/config/init.lua\")\n\n" +
        "-- Your changes go here: updates never touch this file.\n" +
        "-- For more plugins create lua/personal/plugins.lua in this folder, with the same format as LazyVim.\n";

    static string Folder(string variable, string otherwise)
    {
        string value = Environment.GetEnvironmentVariable(variable);
        return string.IsNullOrEmpty(value) ? otherwise : value;
    }

    // The rules of Windows: a backslash counts double only before a quote.
    static string Quote(string text)
    {
        var result = new StringBuilder("\"");
        int slashes = 0;
        foreach (char c in text)
        {
            if (c == '\\') { slashes++; continue; }
            result.Append('\\', c == '"' ? slashes * 2 + 1 : slashes);
            slashes = 0;
            result.Append(c);
        }
        return result.Append('\\', slashes * 2).Append('"').ToString();
    }

    static string GitRoot(string folder)
    {
        for (var at = new DirectoryInfo(folder); at != null; at = at.Parent)
            if (Directory.Exists(Path.Combine(at.FullName, ".git")) || File.Exists(Path.Combine(at.FullName, ".git"))) return at.FullName;
        return folder;
    }

    [STAThread]
    static int Main(string[] arguments)
    {
        try
        {
            string app = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

            string own = Path.Combine(Folder("XDG_CONFIG_HOME", local), "neovim-ide-app", "init.lua");
            if (!File.Exists(own))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(own));
                File.WriteAllText(own, Start);
            }

            var info = new ProcessStartInfo(Path.Combine(app, "bin", "neovide.exe"));
            info.UseShellExecute = false;
            info.EnvironmentVariables["NEOVIM_IDE_HOME"] = app;
            info.EnvironmentVariables["NVIM_APPNAME"] = "neovim-ide-app";
            info.EnvironmentVariables["NEOVIM_BIN"] = Path.Combine(app, "nvim", "bin", "nvim.exe");
            info.EnvironmentVariables["NEOVIDE_ICON"] = Path.Combine(app, "neovim-ide.ico");
            // At the end: the programs of the user come first.
            info.EnvironmentVariables["PATH"] = Environment.GetEnvironmentVariable("PATH") + ";" + Path.Combine(app, "bin") + ";" + Path.Combine(app, "nvim", "bin");
            info.EnvironmentVariables.Remove("IDE_PROJECT");

            var files = new List<string>();
            if (arguments.Length == 0)
            {
                string projects = Folder("IDE_PROJECTS", Path.Combine(home, "progetti"));
                Directory.CreateDirectory(projects);
                info.WorkingDirectory = projects;
            }
            else if (Directory.Exists(arguments[0]))
            {
                info.WorkingDirectory = Path.GetFullPath(arguments[0]);
                info.EnvironmentVariables["IDE_PROJECT"] = "1";
            }
            else
            {
                foreach (string name in arguments) files.Add(Path.GetFullPath(name));
                string folder = Path.GetDirectoryName(files[0]);
                info.WorkingDirectory = Directory.Exists(folder) ? GitRoot(folder) : home;
            }

            var line = new StringBuilder();
            // The option follows "Open maximized" in the Settings window.
            string state = Path.Combine(Folder("XDG_STATE_HOME", local), "neovim-ide-app-data", "ide.json");
            if (!File.Exists(state) || !File.ReadAllText(state).Contains("\"maximized\":false")) line.Append("--maximized ");
            foreach (string name in files) line.Append(Quote(name)).Append(' ');
            info.Arguments = line.ToString();
            Process.Start(info);
            return 0;
        }
        catch (Exception problem)
        {
            MessageBox.Show(problem.Message, "Neovim IDE", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
