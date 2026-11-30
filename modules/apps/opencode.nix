# opencode - AI coding agent wired to local llama-server (with cold-wake timeout & VRAM unload helper)
{
  apps.opencode = {
    enable = true;
    scope = "home";
    module =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.opencode ];

        # Instant manual VRAM release before gaming (works with llama-swap /unload or systemd sleep)
        home.shellAliases = {
          llm-unload = "curl -fsS -X POST http://127.0.0.1:8080/unload || sudo systemctl restart llama-server";
        };

        xdg.configFile."opencode/opencode.json".text = builtins.toJSON {
          "$schema" = "https://opencode.ai/config.json";
          model = "llamacpp/qwen3.5-9b";
          small_model = "llamacpp/qwen3.5-9b";
          provider = {
            llamacpp = {
              npm = "@ai-sdk/openai-compatible";
              name = "Local llama.cpp (RTX 4070 Ti)";
              options = {
                baseURL = "http://127.0.0.1:8080/v1";
                apiKey = "sk-local";
                # Allow time for cold model reload into VRAM after idle sleep/unload
                timeout = 120000;
              };
              models = {
                "qwen3.5-9b" = {
                  name = "Qwen 3.5 9B Instruct";
                  tool_call = true;
                  reasoning = true;
                  limit = {
                    context = 32768;
                    output = 8192;
                  };
                };
              };
            };
          };
        };
      };
  };
}
