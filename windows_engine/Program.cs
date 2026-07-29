using System.Text.Json;

Console.WriteLine("Engine Started");

string? line;

while ((line = Console.ReadLine()) != null)
{
    try
    {
        using JsonDocument doc = JsonDocument.Parse(line);

        var method = doc.RootElement.GetProperty("method").GetString();

        if (method == "ping")
        {
            var response = new
            {
                id = 1,
                result = "pong"
            };

            Console.WriteLine(JsonSerializer.Serialize(response));
        }
    }
    catch (Exception ex)
    {
        Console.WriteLine(JsonSerializer.Serialize(new
        {
            error = ex.Message
        }));
    }
}