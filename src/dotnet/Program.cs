using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

internal sealed record Options(
    string CaseName,
    string DataPath,
    long Expected,
    int Iterations,
    int Warmup);

internal sealed record Result(
    [property: JsonPropertyName("case")]
    string Case,
    [property: JsonPropertyName("engine")]
    string Engine,
    [property: JsonPropertyName("version")]
    string Version,
    [property: JsonPropertyName("lines")]
    int Lines,
    [property: JsonPropertyName("read_ms")]
    double ReadMs,
    [property: JsonPropertyName("iteration_ms")]
    double[] IterationMs,
    [property: JsonPropertyName("avg_ms")]
    double AvgMs,
    [property: JsonPropertyName("matches")]
    long Matches);

internal static partial class Program
{
    private const string Pattern = "\\\"TSLA.*?\\\"";

    private static readonly Regex PlainRegex =
        new(Pattern, RegexOptions.CultureInvariant);

    private static readonly Regex CompiledRegex =
        new(Pattern, RegexOptions.CultureInvariant | RegexOptions.Compiled);

    private static readonly Regex NonBacktrackingRegex =
        new(Pattern, RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

    private static int Main(string[] args)
    {
        Options options;
        try
        {
            options = ParseArgs(args);
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 2;
        }

        var readStopwatch = Stopwatch.StartNew();
        var lines = File.ReadAllLines(options.DataPath);
        readStopwatch.Stop();

        Regex regex = options.CaseName switch
        {
            "dotnet-regex" => PlainRegex,
            "dotnet-compiled" => CompiledRegex,
            "dotnet-generated" => InfoLineRegex(),
            "dotnet-nonbacktracking" => NonBacktrackingRegex,
            _ => throw new InvalidOperationException($"unsupported case: {options.CaseName}")
        };

        for (var i = 0; i < options.Warmup; i++)
        {
            var matches = MatchLines(lines, regex);
            if (matches != options.Expected)
            {
                Console.Error.WriteLine($"warmup match mismatch: {matches} != {options.Expected}");
                return 1;
            }
        }

        var iterationMs = new double[options.Iterations];
        long lastMatches = 0;
        for (var i = 0; i < options.Iterations; i++)
        {
            var stopwatch = Stopwatch.StartNew();
            lastMatches = MatchLines(lines, regex);
            stopwatch.Stop();
            if (lastMatches != options.Expected)
            {
                Console.Error.WriteLine($"match mismatch: {lastMatches} != {options.Expected}");
                return 1;
            }
            iterationMs[i] = stopwatch.Elapsed.TotalMilliseconds;
        }

        var result = new Result(
            options.CaseName,
            options.CaseName switch
            {
                "dotnet-regex" => ".NET Regex",
                "dotnet-compiled" => ".NET RegexOptions.Compiled",
                "dotnet-generated" => ".NET GeneratedRegex",
                "dotnet-nonbacktracking" => ".NET RegexOptions.NonBacktracking",
                _ => ".NET Regex"
            },
            Environment.Version.ToString(),
            lines.Length,
            readStopwatch.Elapsed.TotalMilliseconds,
            iterationMs,
            iterationMs.Average(),
            lastMatches);

        Console.WriteLine(JsonSerializer.Serialize(result, JsonContext.Default.Result));
        return 0;
    }

    private static Options ParseArgs(string[] args)
    {
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        for (var i = 0; i < args.Length; i++)
        {
            if (!args[i].StartsWith("--", StringComparison.Ordinal))
            {
                throw new ArgumentException($"unknown argument: {args[i]}");
            }
            if (i + 1 >= args.Length)
            {
                throw new ArgumentException($"missing value for {args[i]}");
            }
            values[args[i][2..]] = args[++i];
        }

        var options = new Options(
            Get(values, "case"),
            Get(values, "data"),
            long.Parse(Get(values, "expected")),
            int.Parse(Get(values, "iterations")),
            int.Parse(Get(values, "warmup")));

        if (options.Iterations <= 0 || options.Warmup < 0 || options.Expected < 0)
        {
            throw new ArgumentException("invalid iteration, warmup, or expected value");
        }
        return options;
    }

    private static string Get(Dictionary<string, string> values, string key) =>
        values.TryGetValue(key, out var value)
            ? value
            : throw new ArgumentException($"missing --{key}");

    private static long MatchLines(string[] lines, Regex regex)
    {
        long matches = 0;
        foreach (var line in lines)
        {
            if (regex.IsMatch(line))
            {
                matches++;
            }
        }
        return matches;
    }

    [GeneratedRegex(Pattern, RegexOptions.CultureInvariant)]
    private static partial Regex InfoLineRegex();
}

[JsonSerializable(typeof(Result))]
internal sealed partial class JsonContext : JsonSerializerContext;
