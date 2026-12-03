namespace BannedApiCanary;

public static class Canary
{
    public static void Delete(string path) => System.IO.File.Delete(path);
    public static void DeleteTree(string path) => System.IO.Directory.Delete(path, true);
}
