#include <iostream>
#include <string>
using namespace std;

const int WYS = 7, SZER = 13;

string mapa[WYS] = {
    "#############",
    "#S..#.......#",
    "#.#.#.###.#.#",
    "#.#...#...#.#",
    "#.#####.###.#",
    "#.......#..K#",
    "#############"
};

int odl[WYS][SZER];
int skad[WYS][SZER];
int kolejka[WYS * SZER];
int dr[4] = {-1, 1, 0, 0};
int dc[4] = {0, 0, -1, 1};

int main() {
    int sr = 0, sc = 0, kr = 0, kc = 0;
    for (int r = 0; r < WYS; r++) {
        for (int c = 0; c < SZER; c++) {
            odl[r][c] = -1;
            if (mapa[r][c] == 'S') { sr = r; sc = c; }
            if (mapa[r][c] == 'K') { kr = r; kc = c; }
        }
    }

    int glowa = 0, ogon = 0;
    kolejka[ogon++] = sr * SZER + sc;
    odl[sr][sc] = 0;

    while (glowa < ogon) {
        int v = kolejka[glowa++];
        int r = v / SZER, c = v % SZER;
        if (r == kr && c == kc) break;
        for (int d = 0; d < 4; d++) {
            int nr = r + dr[d], nc = c + dc[d];
            if (mapa[nr][nc] == '#' || odl[nr][nc] != -1) continue;
            odl[nr][nc] = odl[r][c] + 1;
            skad[nr][nc] = v;
            kolejka[ogon++] = nr * SZER + nc;
        }
    }

    if (odl[kr][kc] == -1) {
        cout << "Brak drogi!" << endl;
        return 1;
    }

    int v = skad[kr][kc];
    while (v != sr * SZER + sc) {
        mapa[v / SZER][v % SZER] = '*';
        v = skad[v / SZER][v % SZER];
    }

    cout << "Najkrotsza droga: " << odl[kr][kc] << " krokow" << endl;
    for (int r = 0; r < WYS; r++) cout << mapa[r] << endl;
    return 0;
}