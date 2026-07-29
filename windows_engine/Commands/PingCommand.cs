using WindowsEngine.Models;

namespace WindowsEngine.Commands;

public static class PingCommand
{
    public static IpcResponse Execute(int id)
    {
        return new IpcResponse
        {
            Id = id,
            Result = new
            {
                message = "pong",
                protocolVersion = "1.0",
                engine = "Windows Engine"
            }
        };
    }
}