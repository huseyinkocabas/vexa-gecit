namespace Gecit.App;

public enum StateKind { Off, Starting, EngineRunning, Verifying, Partial, Verified, Stopping, Failed }

/// <summary>
/// Kullanıcının gördüğü durum. "Motor çalışıyor" erişim olduğu anlamına gelmez; yalnızca doğrulama raporu
/// durumu Partial ya da Verified yapabilir.
/// </summary>
public sealed record ConnectionState(StateKind Kind, string? Reason = null)
{
    public static readonly ConnectionState Off = new(StateKind.Off);
    public static ConnectionState Failed(string why) => new(StateKind.Failed, why);

    public bool IsActive => Kind is not (StateKind.Off or StateKind.Failed);
    public bool IsBusy => Kind is StateKind.Starting or StateKind.Verifying or StateKind.Stopping;
    /// <summary>Bağlantı kurulu ve ölçülmüş ya da ölçülebilir durumda.</summary>
    public bool IsSettled => Kind is StateKind.Verified or StateKind.Partial or StateKind.EngineRunning;

    public string Title => Kind switch
    {
        StateKind.Off => "Kapalı",
        StateKind.Starting => "Başlatılıyor",
        StateKind.EngineRunning => "Motor çalışıyor",
        StateKind.Verifying => "Bağlantı doğrulanıyor",
        StateKind.Partial => "Kısmi erişim",
        StateKind.Verified => "Erişim doğrulandı",
        StateKind.Stopping => "Durduruluyor",
        _ => "Müdahale gerekiyor",
    };
}

public enum EventKind { StartRequested, EngineReady, VerificationStarted, VerificationFinished, StopRequested, Stopped, EngineExited, Failure }

public sealed record StateEvent(EventKind Kind, Outcome? Outcome = null, bool Restarting = false, string? Reason = null)
{
    public static implicit operator StateEvent(EventKind kind) => new(kind);
}

public static class StateMachine
{
    /// <summary>Saf geçiş işlevi; geçersiz olaylar durumu değiştirmez.</summary>
    public static ConnectionState Reduce(ConnectionState s, StateEvent e) => (s.Kind, e.Kind) switch
    {
        (StateKind.Off or StateKind.Failed, EventKind.StartRequested) => new(StateKind.Starting),
        (StateKind.Starting, EventKind.EngineReady) => new(StateKind.EngineRunning),
        (StateKind.EngineRunning or StateKind.Partial or StateKind.Verified, EventKind.VerificationStarted) => new(StateKind.Verifying),
        (StateKind.Verifying, EventKind.VerificationFinished) => e.Outcome!.Kind switch
        {
            OutcomeKind.Verified => new(StateKind.Verified),
            OutcomeKind.Partial => new(StateKind.Partial),
            _ => ConnectionState.Failed(e.Outcome.Reason ?? "Bağlantı doğrulanamadı."),
        },
        (_, EventKind.StopRequested) when s.IsActive => new(StateKind.Stopping),
        (StateKind.Stopping or StateKind.Failed or StateKind.Off, EventKind.Stopped) => ConnectionState.Off,
        (not StateKind.Stopping, EventKind.EngineExited) when s.IsActive =>
            e.Restarting ? new(StateKind.Starting) : ConnectionState.Failed("Motor beklenmedik şekilde kapandı."),
        (not StateKind.Off, EventKind.Failure) => ConnectionState.Failed(e.Reason ?? "Bilinmeyen hata."),
        _ => s,
    };
}
