// Przyklad: gra "zgadnij liczbe" (rand, while, switch)
// Uruchom: cpp /iskra/lib/cpp/przyklady/zgadnij.cpp
#include <iostream>
#include <cstdlib>
#include <ctime>
using namespace std;

int main() {
    srand(time(NULL));
    int sekret = rand() % 100 + 1;
    int proba, ruchy = 0;
    cout << "Mysle o liczbie od 1 do 100. Zgadnij!" << endl;
    while (true) {
        cout << "Twoj strzal: ";
        if (!(cin >> proba)) {
            cout << "To nie liczba." << endl;
            return 1;
        }
        ruchy++;
        if (proba < sekret) cout << "Za malo." << endl;
        else if (proba > sekret) cout << "Za duzo." << endl;
        else break;
    }
    cout << "Brawo! Udalo sie w " << ruchy << " ruchach. ";
    switch (ruchy) {
        case 1: cout << "Niesamowite!"; break;
        case 2: case 3: case 4: cout << "Swietnie!"; break;
        default: cout << "Niezle.";
    }
    cout << endl;
    return 0;
}
