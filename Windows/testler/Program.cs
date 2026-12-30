using System.Collections.Concurrent;
using System.Diagnostics;
using System.Reflection;
using System.Runtime.CompilerServices;
using Gecit.Engine;

namespace Gecit.Testler;

/// <summary>Test işaretleri. Network olanlar gerçek internete çıkar ve yalnızca --ag ile çalışır.</summary>
[AttributeUsage(AttributeTargets.Method)]
public sealed class TestAttribute : Attribute { public bool Network { get; init; } }

public sealed class CheckFailed(string message) : Exception(message);
public sealed class Skipped(string message) : Exception(message);

public static class Expect
{
    public static void That(bool condition, string? detail = null,
        [CallerArgumentExpression(nameof(condition))] string? expression = null, [CallerLineNumber] int line = 0)
    {
        if (!condition) throw new CheckFailed($"satır {line}: {expression}{(detail is null ? "" : $" [{detail}]")}");
    }

    public static void Equal<T>(T expected, T actual, [CallerLineNumber] int line = 0)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual)) throw new CheckFailed($"satır {line}: beklenen {expected}, gelen {actual}");
    }

    public static async Task Eventually(Func<Task<bool>> condition, int seconds = 5, [CallerLineNumber] int line = 0)
    {
        var started = Stopwatch.GetTimestamp();
        while (!await condition())
        {
            if (Stopwatch.GetElapsedTime(started).TotalSeconds > seconds) throw new CheckFailed($"satır {line}: {seconds} saniyede gerçekleşmedi");
            await Task.Delay(50);
        }
    }

    public static Task Eventually(Func<bool> condition, int seconds = 5, [CallerLineNumber] int line = 0) =>
        Eventually(() => Task.FromResult(condition()), seconds, line);
}

public static class Program
{
    public static async Task<int> Main(string[] args)
    {
        // Süreç testleri motoru bu dosyanın kendisiyle başlatır; uygulamadaki düzenle aynıdır.
        if (args is [EngineProgram.ModeArgument, ..]) return await EngineProgram.RunAsync(args[1..], _ => { });
        if (args is ["--bekle"]) { await Task.Delay(TimeSpan.FromMinutes(1)); return 0; }

        var network = args.Contains("--ag");
        var filter = args.FirstOrDefault(a => !a.StartsWith("--", StringComparison.Ordinal));
        int passed = 0, failed = 0, skipped = 0;
        var tests = typeof(Program).Assembly.GetTypes().SelectMany(t => t.GetMethods(BindingFlags.Static | BindingFlags.Public))
            .Select(m => (Method: m, Info: m.GetCustomAttribute<TestAttribute>()))
            .Where(t => t.Info is not null && t.Info.Network == network)
            .Where(t => filter is null || $"{t.Method.DeclaringType!.Name}.{t.Method.Name}".Contains(filter, StringComparison.OrdinalIgnoreCase));
        foreach (var (method, _) in tests)
        {
            var name = $"{method.DeclaringType!.Name}.{method.Name}";
            var started = Stopwatch.GetTimestamp();
            try
            {
                if (method.Invoke(null, null) is Task task) await task.WaitAsync(TimeSpan.FromSeconds(network ? 90 : 30));
                passed++;
                Console.WriteLine($"  geçti    {name} ({(int)Stopwatch.GetElapsedTime(started).TotalMilliseconds} ms)");
            }
            catch (Exception e)
            {
                var error = e is TargetInvocationException { InnerException: { } inner } ? inner : e;
                if (error is Skipped) { skipped++; Console.WriteLine($"  atlandı  {name}: {error.Message}"); continue; }
                failed++;
                Console.WriteLine($"  KALDI    {name}: {(error is CheckFailed ? error.Message : error)}");
            }
        }
        if (Directory.Exists(Fixtures.TempRoot)) Directory.Delete(Fixtures.TempRoot, recursive: true);
        Console.WriteLine($"\n{passed} geçti, {failed} kaldı, {skipped} atlandı");
        return failed == 0 ? 0 : 1;
    }

    /// <summary>Arayüz iş parçacığı gibi davranan tek iş parçacıklı bağlam (AppModel testleri için).</summary>
    public static Task RunSingleThreaded(Func<Task> body)
    {
        var done = new TaskCompletionSource();
        var thread = new Thread(() =>
        {
            var context = new PumpContext();
            SynchronizationContext.SetSynchronizationContext(context);
            var task = body();
            task.ContinueWith(_ => context.Complete(), TaskScheduler.Default);
            context.Pump();
            if (task.IsFaulted) done.SetException(task.Exception!.InnerExceptions);
            else done.SetResult();
        }) { IsBackground = true };
        thread.Start();
        return done.Task;
    }

    private sealed class PumpContext : SynchronizationContext
    {
        private readonly BlockingCollection<(SendOrPostCallback, object?)> _queue = [];
        public override void Post(SendOrPostCallback d, object? state) { try { _queue.Add((d, state)); } catch (InvalidOperationException) { } }
        public void Complete() => _queue.CompleteAdding();
        public void Pump() { foreach (var (d, state) in _queue.GetConsumingEnumerable()) d(state); }
    }
}
