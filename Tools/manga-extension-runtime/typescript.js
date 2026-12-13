import { transform } from 'sucrase';

// Providers are often published as TypeScript; only the types need to go. JavaScriptCore runs the rest as it is.
globalThis.__harborStripTypes = (source) =>
  transform(source, { transforms: ['typescript'], disableESTransforms: true, keepUnusedImports: false }).code;
