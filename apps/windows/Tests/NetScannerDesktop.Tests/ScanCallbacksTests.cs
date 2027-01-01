using System;
using System.Collections.Generic;
using System.Threading;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class ScanCallbacksTests
{
    /// <summary>Holds posted callbacks until told, as a busy UI thread does.</summary>
    private sealed class Queue : SynchronizationContext
    {
        private readonly Queue<Action> posted = new();

        public override void Post(SendOrPostCallback d, object? state) => posted.Enqueue(() => d(state));

        public void Run()
        {
            while (posted.TryDequeue(out Action? next))
            {
                next();
            }
        }
    }

    [Fact]
    public void Late_output_of_a_cancelled_scan_does_not_reach_the_next_one()
    {
        var ui = new Queue();
        SynchronizationContext? before = SynchronizationContext.Current;
        SynchronizationContext.SetSynchronizationContext(ui);
        try
        {
            var callbacks = new ScanCallbacks();
            var ports = new List<string>();

            IProgress<int> first = callbacks.Create<int>(p => ports.Add($"first {p}"));
            first.Report(22);
            ui.Run();
            first.Report(80); // on its way when the scan is cancelled
            callbacks.End();

            IProgress<int> second = callbacks.Create<int>(p => ports.Add($"second {p}"));
            first.Report(443);
            second.Report(53);
            ui.Run();

            Assert.Equal(["first 22", "second 53"], ports);
        }
        finally
        {
            SynchronizationContext.SetSynchronizationContext(before);
        }
    }
}
