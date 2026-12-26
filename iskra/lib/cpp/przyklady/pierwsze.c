/* Przyklad w C: sito Eratostenesa, printf i scanf
   Uruchom: cpp /iskra/lib/cpp/przyklady/pierwsze.c */
#include <stdio.h>
#include <string.h>

#define MAX 10000

int sito[MAX + 1];

int main(void) {
    int n, i, j, ile = 0;
    printf("Liczby pierwsze do (najwyzej %d): ", MAX);
    if (scanf("%d", &n) != 1 || n < 2 || n > MAX) {
        printf("Niepoprawna liczba.\n");
        return 1;
    }
    memset(sito, 0, sizeof(sito));
    for (i = 2; i * i <= n; i++)
        if (!sito[i])
            for (j = i * i; j <= n; j += i) sito[j] = 1;
    for (i = 2; i <= n; i++) {
        if (!sito[i]) {
            printf("%5d", i);
            ile++;
            if (ile % 8 == 0) printf("\n");
        }
    }
    printf("\nRazem: %d\n", ile);
    return 0;
}
