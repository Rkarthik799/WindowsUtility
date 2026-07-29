namespace WindowsEngine.Models;

public class IpcRequest
{
    public int Id { get; set; }

    public string Method { get; set; } = "";

    public object? Params { get; set; }
}