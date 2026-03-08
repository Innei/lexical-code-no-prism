import {defineConfig} from 'tsup';

export default defineConfig({
  entry: ['src/index.ts'],
  format: ['cjs', 'esm'],
  dts: true,
  sourcemap: true,
  clean: true,
  external: ['lexical', '@lexical/utils'],
  treeshake: true,
  esbuildOptions(options) {
    options.alias = {
      'shared/invariant': './src/shared/invariant.ts',
    };
  },
});
