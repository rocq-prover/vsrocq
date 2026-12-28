import react from "@vitejs/plugin-react";
import { resolve } from "path";
import { defineConfig } from "vite";
import libCss from "vite-plugin-libcss";

// https://vite.dev/config/
export default defineConfig({
    plugins: [react(), libCss()],
    build: {
        lib: {
            entry: resolve(import.meta.dirname, "src/main.tsx"),
            formats: ["es"],
        },
        rolldownOptions: {
            external: ["react"],
            output: {
                globals: {
                    react: "React",
                },
            },
        },
    },
});
