using System;
using System.Text;
using System.Security.Cryptography;
internal static class Credential {
    private static int Main(string[] args) {
        byte[] plain = null;
        try {
            if (args.Length != 1 || (args[0] != "Protect" && args[0] != "Unprotect")) return 2;
            Console.InputEncoding = new UTF8Encoding(false); Console.OutputEncoding = new UTF8Encoding(false);
            string input = Console.In.ReadToEnd();
            byte[] entropy = Encoding.UTF8.GetBytes("Wonderkid Connector device credential v1");
            if (args[0] == "Protect") {
                plain = Encoding.UTF8.GetBytes(input);
                Console.Out.Write(Convert.ToBase64String(ProtectedData.Protect(plain, entropy, DataProtectionScope.CurrentUser)));
            } else {
                plain = ProtectedData.Unprotect(Convert.FromBase64String(input), entropy, DataProtectionScope.CurrentUser);
                Console.Out.Write(Encoding.UTF8.GetString(plain));
            }
            return 0;
        } catch { Console.Error.WriteLine("Windows credential protection failed."); return 1; }
        finally { if (plain != null) Array.Clear(plain, 0, plain.Length); }
    }
}
