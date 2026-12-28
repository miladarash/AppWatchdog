# App Watchdog

Starts your application only when the database server is reachable, and restarts it after a connection error. Works on Windows 10 and 11 with the built-in Windows PowerShell.

## Files

| File | Purpose |
|---|---|
| `AppWatchdog.ps1` | The watchdog script |
| `config.txt` | Settings |
| `Start.cmd` | Launcher that runs the script without a console window |
| `assets\splash.png` | Your splash image

## Quick start

1. Edit `config.txt`. At minimum set `AppPath`, `DbHost`, `DbPort` and `WindowTitle`.
2. Double-click `Start.cmd`.

To use another config file:

    Start.cmd "C:\path\other-config.txt"

For a desktop icon, create a shortcut to `Start.cmd`. You can add the config path at the end of the shortcut's Target. Use this shortcut instead of the app's own.

## How it works

1. **Startup.** The splash appears and the script tries to open a TCP connection to `DbHost:DbPort`. It retries until it succeeds `RequiredSuccesses` times in a row.
2. **Launch.** It starts the app (or attaches to it if already running) and closes the splash when the app window appears.
3. **Monitoring.** Every `MonitorIntervalMs` it looks for the error window.
4. **Recovery.** It shows the splash without closing the app, waits for the database, force-closes the app, starts it again and closes the splash.
5. **Exit.** When you close the app, the watchdog stops.

Unsaved data in the app is lost when it is force-closed.

## Configuration

One `Name=Value` per line. Lines starting with `#` are comments. Relative paths start from the config file's folder. Paths may contain variables such as `%LOCALAPPDATA%`. Save the file as UTF-8.

### Application

| Setting | Default | Meaning |
|---|---|---|
| `AppPath` | (required) | Full path to the exe |
| `AppArguments` | empty | Command-line arguments |
| `ProcessName` | exe name | Process to monitor, without `.exe`. Set it if `AppPath` is a launcher that starts a different exe |
| `AppStartTimeoutSeconds` | 30 | Longest wait for the app window |

### Database

| Setting | Default | Meaning |
|---|---|---|
| `DbHost` | (required) | Server name or IP address |
| `DbPort` | 1433 | SQL Server 1433, MySQL 3306, PostgreSQL 5432, Oracle 1521, Firebird 3050 |
| `ConnectTimeoutMs` | 3000 | Time limit for one attempt |
| `CheckIntervalSeconds` | 3 | Pause between attempts |
| `RequiredSuccesses` | 2 | Successes in a row needed. Raise it for an unstable network |

### Error detection

| Setting | Default | Meaning |
|---|---|---|
| `WindowTitle` | empty | Exact title of the app window |
| `ErrorTextContains` | empty | Text from the error message. Separate alternatives with `\|`. Not case-sensitive |
| `MonitorIntervalMs` | 1000 | How often to check |

- With `ErrorTextContains` empty, **any** two visible windows with the same title count as an error.
- With it set, the window's text must also match. This is safer. A window drawn without standard controls (for example WPF or Java) may not be readable; in that case leave it empty.

### Splash and log

| Setting | Default | Meaning |
|---|---|---|
| `SplashImage` | empty | PNG, JPG, BMP or GIF. Without it, a black box with status text is shown |
| `SplashFullScreen` | false | `true` covers the main screen, which keeps users from clicking the app during recovery |
| `LogFile` | `watchdog.log` | Leave the value empty to disable. The file is never trimmed |

## Troubleshooting

| Problem | What to check |
|---|---|
| Splash never closes | `DbHost` and `DbPort`, and the firewall. Test in PowerShell: `Test-NetConnection 192.168.1.10 -Port 1433` |
| Error window not detected | `WindowTitle` must match exactly. Try with `ErrorTextContains` empty |
| App restarts when it should not | Set `ErrorTextContains` to words that only the error shows |
| "Could not terminate the application" | Run the watchdog as administrator |
| Nothing happens on start | A watchdog for this config may already be running. Check `watchdog.log` |

To stop the watchdog during the splash, click the splash and press **Esc**. While it is only monitoring, closing the app stops it.
