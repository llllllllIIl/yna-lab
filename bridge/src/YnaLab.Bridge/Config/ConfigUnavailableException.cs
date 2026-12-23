namespace YnaLab.Bridge.Config;

/// <summary>
/// config.json exists but cannot be read now. The pairings are probably fine, so the phone gets a 503
/// ("try again") and never a 401 ("not paired").
/// </summary>
public sealed class ConfigUnavailableException(Exception cause)
    : Exception("Non riesco a leggere le impostazioni sul PC. Riprova tra poco.", cause);
