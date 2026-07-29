namespace WindowsEngine.Models;

public class IpcResponse
{
    public int Id { get; set; }

    public object? Result { get; set; }

    public object? Error { get; set; }
}