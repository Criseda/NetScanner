using System;
using System.Collections.Generic;

namespace NetScannerDesktop.Services;

/// <summary>
/// The last lines of what the engine said during a scan. Bounded, as a scan
/// of a /16 can say 65,000.
/// </summary>
public sealed class EngineLog
{
    public const int MaxLines = 800;

    private readonly Queue<string> lines = new();
    private int dropped;

    public void Append(string line)
    {
        lines.Enqueue(line);
        if (lines.Count > MaxLines)
        {
            lines.Dequeue();
            dropped++;
        }
    }

    public override string ToString() =>
        (dropped > 0 ? $"({dropped:N0} earlier lines left out){Environment.NewLine}" : string.Empty) +
        string.Join(Environment.NewLine, lines);
}
