# WPF アプリに「確認用の起動（--probe）」と「撮影の口」を足す

別のデスクトップは画面に合成されないので、OS 側の撮影（PrintWindow・画面のコピー）は真っ白になる。
撮影が要るときは、アプリ自身に描かせる（`RenderTargetBitmap`）。そのための小さな仕掛けを案件のアプリに足す。

**案件のコードを変えることになるので、足す前に変更するファイルと内容をユーザーに示し、承認を得る。**
撮影が要らない確認（画面の文字・ボタンの有効無効・件数を読むだけ）なら、この仕掛けは要らない。

## 約束（ドライバ側の `Request-AppCapture` と合わせる）

| No | 約束 |
|---|---|
| A1 | `アプリ.exe --probe <フォルダ>` で起動したときだけ動く。普段の起動には何も足さない |
| A2 | `<フォルダ>\<名前>.capture` が置かれたら、前面の窓を描いて `<フォルダ>\<名前>.png` を書き、依頼のファイルを消す |
| A3 | 失敗したら `<フォルダ>\<名前>.error` に理由を書く |
| A4 | データ（設定・保存ファイル）は `<フォルダ>\data` に置き、使っている人のデータに書き込まない |
| A5 | 想定外のエラーはメッセージを出さず `<フォルダ>\app-error.txt` に書く（見えない場所でメッセージが出ると止まる） |

## 撮影の口（そのまま写して名前空間だけ合わせる）

```csharp
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

/// <summary>
/// 確認用の起動（--probe <フォルダ>）のときだけ動く撮影の口。
/// <名前>.capture が置かれたら、前面の窓を WPF 自身に描かせて <名前>.png を書く
/// </summary>
public sealed class ProbeCaptureService : IDisposable
{
    private readonly string _directory;
    private readonly Dispatcher _dispatcher;
    private FileSystemWatcher? _watcher;

    public ProbeCaptureService(string directory, Dispatcher dispatcher)
    {
        _directory = directory;
        _dispatcher = dispatcher;
    }

    public void Start()
    {
        Directory.CreateDirectory(_directory);
        _watcher = new FileSystemWatcher(_directory, "*.capture") { EnableRaisingEvents = true };
        _watcher.Created += (_, e) => Enqueue(e.FullPath);
        foreach (var request in Directory.EnumerateFiles(_directory, "*.capture"))
        {
            Enqueue(request);   // 起動前に置かれた依頼も拾う
        }
    }

    // 画面の更新（レイアウト・描画）が落ち着いてから撮る
    private void Enqueue(string requestPath) =>
        _dispatcher.InvokeAsync(() => Capture(requestPath), DispatcherPriority.ApplicationIdle);

    private void Capture(string requestPath)
    {
        var name = Path.GetFileNameWithoutExtension(requestPath);
        try
        {
            var window = Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive)
                ?? Application.Current.MainWindow
                ?? throw new InvalidOperationException("撮る窓がありません");
            SaveWindowImage(window, Path.Combine(_directory, name + ".png"));
        }
        catch (Exception ex)
        {
            File.WriteAllText(Path.Combine(_directory, name + ".error"), ex.Message);
        }
        finally
        {
            try { File.Delete(requestPath); } catch (IOException) { }
        }
    }

    /// <summary>窓の中身を PNG に書く。枠とタイトルは OS が描く部分なので写らない</summary>
    public static void SaveWindowImage(Window window, string path)
    {
        if (window.Content is not FrameworkElement root)
        {
            throw new InvalidOperationException("窓の中身がありません");
        }

        root.UpdateLayout();
        var dpi = VisualTreeHelper.GetDpi(window);
        var size = new Rect(0, 0, root.ActualWidth, root.ActualHeight);
        var width = (int)Math.Ceiling(root.ActualWidth * dpi.DpiScaleX);
        var height = (int)Math.Ceiling(root.ActualHeight * dpi.DpiScaleY);

        // 毎回新しく描かせる（使い回すと古い絵が出ることがある）
        var content = new RenderTargetBitmap(width, height, dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
        content.Render(root);

        // 中身は背景が透明なので、窓の背景色の上に重ねる
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(window.Background ?? Brushes.White, null, size);
            dc.DrawImage(content, size);
        }

        var image = new RenderTargetBitmap(width, height, dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
        image.Render(visual);

        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        var temp = path + ".tmp";
        using (var stream = File.Create(temp))
        {
            encoder.Save(stream);
        }

        File.Move(temp, path, overwrite: true);   // 書き終わってから名前を付ける
    }

    public void Dispose() => _watcher?.Dispose();
}
```

## App.xaml.cs への組み込み

```csharp
private string? _probeDirectory;
private ProbeCaptureService? _probe;

protected override void OnStartup(StartupEventArgs e)
{
    _probeDirectory = GetProbeDirectory(e.Args);
    // A4: 確認用の起動では、データの置き場を <フォルダ>\data に変える（案件の設定の仕組みに合わせて書く）
    // A5: DispatcherUnhandledException で、_probeDirectory があればメッセージを出さず app-error.txt に書く
    base.OnStartup(e);
}

// 最初の窓を出した後に撮影の口を開く。Prism なら OnInitialized、素の WPF なら MainWindow の Loaded で
protected override void OnInitialized()
{
    base.OnInitialized();
    if (_probeDirectory is not null)
    {
        _probe = new ProbeCaptureService(_probeDirectory, Dispatcher);
        _probe.Start();
    }
}

public static string? GetProbeDirectory(IReadOnlyList<string> args)
{
    for (var i = 0; i < args.Count - 1; i++)
    {
        if (string.Equals(args[i], "--probe", StringComparison.OrdinalIgnoreCase))
        {
            return Path.GetFullPath(args[i + 1]);
        }
    }

    return null;
}
```

## 実例

- SessionManagementTool（セッションボード）: `src/SessionBoard/App.xaml.cs`・`src/SessionBoard/Infrastructure/Probe/ProbeCaptureService.cs`・`tools/ui-probe/`
- takumafoods.co.jp.demo.mock: `tools/ui-probe/`（アプリを別プロセスで起動せず、窓をプローブの中で作って測る形。撮影の考え方は同じ）
