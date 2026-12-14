import type { AddressInfo } from 'node:net';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { server } from '../src/server.ts';

describe('serveur HTTP', () => {
    let url: string;

    beforeAll(async () => {
        await new Promise<void>((resolve) => server.listen(0, resolve));
        url = `http://localhost:${(server.address() as AddressInfo).port}`;
    });

    afterAll(() => {
        server.close();
    });

    it('répond 200 avec "OK"', async () => {
        const res = await fetch(url);

        expect(res.status).toBe(200);
        expect(await res.text()).toBe('OK\n');
    });
});
