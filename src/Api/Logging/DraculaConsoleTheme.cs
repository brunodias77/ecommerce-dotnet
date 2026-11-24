using Serilog.Sinks.SystemConsole.Themes;

namespace Api.Logging;

public static class DraculaConsoleTheme
{
    public static AnsiConsoleTheme Theme { get; } = new(new Dictionary<ConsoleThemeStyle, string>
    {
        [ConsoleThemeStyle.Text] = "\u001b[38;2;248;248;242m",
        [ConsoleThemeStyle.SecondaryText] = "\u001b[38;2;98;114;164m",
        [ConsoleThemeStyle.TertiaryText] = "\u001b[38;2;98;114;164m",
        [ConsoleThemeStyle.Invalid] = "\u001b[38;2;255;85;85m",
        [ConsoleThemeStyle.Null] = "\u001b[38;2;189;147;249m",
        [ConsoleThemeStyle.Name] = "\u001b[38;2;139;233;253m",
        [ConsoleThemeStyle.String] = "\u001b[38;2;241;250;140m",
        [ConsoleThemeStyle.Number] = "\u001b[38;2;189;147;249m",
        [ConsoleThemeStyle.Boolean] = "\u001b[38;2;189;147;249m",
        [ConsoleThemeStyle.Scalar] = "\u001b[38;2;248;248;242m",
        [ConsoleThemeStyle.LevelVerbose] = "\u001b[38;2;98;114;164m",
        [ConsoleThemeStyle.LevelDebug] = "\u001b[38;2;139;233;253m",
        [ConsoleThemeStyle.LevelInformation] = "\u001b[38;2;80;250;123m",
        [ConsoleThemeStyle.LevelWarning] = "\u001b[38;2;255;184;108m",
        [ConsoleThemeStyle.LevelError] = "\u001b[38;2;255;85;85m",
        [ConsoleThemeStyle.LevelFatal] = "\u001b[38;2;255;85;85m"
    });
}