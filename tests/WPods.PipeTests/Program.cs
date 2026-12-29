using System.Diagnostics;
using System.IO.Pipes;
using System.Reflection;

// Exercise the actual service sender with a client that reads, then stops reading.
Type type = Assembly.Load("WPods.Service").GetType("WPods.Service.PipeSender", throwOnError: true)!;
string name = "wpods-test-" + Guid.NewGuid().ToString("N");
using var server = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
using var client = new NamedPipeClientStream(".", name, PipeDirection.InOut, PipeOptions.Asynchronous);
Task accepting = server.WaitForConnectionAsync();
await client.ConnectAsync();
await accepting;
object sender = Activator.CreateInstance(type, server)!;
MethodInfo send = type.GetMethod("Send")!;
send.Invoke(sender, [new byte[] { 1, 2, 3 }]);
var received = new byte[3];
using (var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5)))
{
    await client.ReadExactlyAsync(received, timeout.Token);
}
if (!received.AsSpan().SequenceEqual(new byte[] { 1, 2, 3 }))
{
    throw new InvalidOperationException("Pipe message was corrupted");
}
var elapsed = Stopwatch.StartNew();
for (int i = 0; i < 500; i++)
{
    send.Invoke(sender, [new byte[65536]]);
}
if (elapsed.Elapsed > TimeSpan.FromSeconds(5))
{
    throw new InvalidOperationException("A stalled client blocked the producer");
}
type.GetMethod("Close")!.Invoke(sender, null);
Console.WriteLine("Pipe delivery and backpressure checks passed.");
