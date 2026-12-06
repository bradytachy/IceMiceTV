import {readFile} from 'node:fs/promises';

const types = {css: 'text/css', html: 'text/html', js: 'text/javascript', json: 'application/json',
  png: 'image/png', txt: 'text/plain'};
export const env = {ASSETS: {async fetch(request) {
  const path = new URL(request.url).pathname.slice(1);
  if (!/^(?:[\w.-]+\/)*[\w.-]+$/.test(path)) return new Response(null, {status: 404});
  try {
    const bytes = await readFile(new URL('./public/' + path, import.meta.url));
    return new Response(bytes, {headers: {'Content-Type': types[path.split('.').pop()]}});
  } catch (error) {
    if (error.code === 'ENOENT') return new Response(null, {status: 404});
    throw error;
  }
}}};
