// Reads a WinRT IRandomAccessStream from .NET Framework — used for SMTC
// album art, which PowerShell cannot reach on its own:
//
//   * PS 5.1 cannot cast the stream returned by Thumbnail.OpenReadAsync() to
//     the projected interface ("The object's type must not be a Windows
//     Runtime type"), and IRandomAccessStream is not IDispatch, so member
//     access gets nowhere. Casting in C# goes through COM interop and works.
//   * The read must be awaited through the Completed callback. Polling
//     IAsyncOperation.Status never leaves "Started" for these
//     provider-backed streams and the bytes never arrive.
//
// Compiled on first use against the WinMD metadata that ships with Windows
// (System32\WinMetadata), so no Windows SDK is needed.
using System;
using System.IO;
using System.Threading;
using Windows.Foundation;
using Windows.Storage.Streams;

public static class WinRtStream
{
    static bool Wait<T>(IAsyncOperation<T> op, int timeoutMs)
    {
        var done = new ManualResetEventSlim(false);
        op.Completed = (o, s) => done.Set();
        if (!done.Wait(timeoutMs)) return false;
        return op.Status == AsyncStatus.Completed;
    }

    static bool Wait<T, P>(IAsyncOperationWithProgress<T, P> op, int timeoutMs)
    {
        var done = new ManualResetEventSlim(false);
        op.Completed = (o, s) => done.Set();
        if (!done.Wait(timeoutMs)) return false;
        return op.Status == AsyncStatus.Completed;
    }

    // Read the whole stream. Chunks use DataReader; the single large read is a
    // fallback for streams that dislike small loads.
    public static byte[] ReadAll(object stream, int timeoutMs)
    {
        var s = (IRandomAccessStream)stream;
        ulong size = s.Size;

        try
        {
            var reader = new DataReader(s.GetInputStreamAt(0));
            try
            {
                var ms = new MemoryStream();
                var chunk = new byte[64 * 1024];
                for (int i = 0; i < 4096; i++)
                {
                    var op = reader.LoadAsync((uint)chunk.Length);
                    if (!Wait(op, timeoutMs)) break;
                    uint n = op.GetResults();
                    if (n == 0) break;
                    reader.ReadBytes(chunk);
                    ms.Write(chunk, 0, (int)n);
                    if (ms.Length >= (long)size && size > 0) break;
                }
                if (ms.Length > 0) return ms.ToArray();
            }
            finally { reader.Dispose(); }
        }
        catch { }

        try
        {
            if (size == 0 || size > 64UL * 1024 * 1024) return new byte[0];
            var buffer = new Windows.Storage.Streams.Buffer((uint)size);
            var op = s.GetInputStreamAt(0).ReadAsync(buffer, (uint)size, InputStreamOptions.Partial);
            if (!Wait(op, timeoutMs)) return new byte[0];
            var result = op.GetResults();
            var bytes = new byte[result.Length];
            if (result.Length == 0) return bytes;
            using (var dr = DataReader.FromBuffer(result)) dr.ReadBytes(bytes);
            return bytes;
        }
        catch { return new byte[0]; }
    }

    public static string SaveAs(object stream, string path, int timeoutMs)
    {
        var bytes = ReadAll(stream, timeoutMs);
        if (bytes == null || bytes.Length == 0) return "";
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
        File.WriteAllBytes(path, bytes);
        return path;
    }
}
