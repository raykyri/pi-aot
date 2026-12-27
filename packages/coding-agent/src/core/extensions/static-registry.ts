import type { ExtensionFactory } from "./types.ts";

/**
 * Compile-time static extension registry for AOT runtimes (e.g. Porffor) where
 * runtime TypeScript transpilation via jiti is unavailable.
 *
 * Keys may be canonical paths, relative paths, or extension names.
 * Populate this map (or generate it before compiling) to bundle extensions statically.
 */
export const staticExtensions: Record<string, ExtensionFactory> = {};

export function resolveStaticExtension(extensionPath: string): ExtensionFactory | undefined {
	return staticExtensions[extensionPath];
}
