// Przyklad: wczytywanie, petle, funkcje i napisy w C++
// Uruchom: cpp /iskra/lib/cpp/przyklady/witaj.cpp
#include <iostream>
#include <string>
using namespace std;

int silnia(int n) {
    if (n <= 1) return 1;
    return n * silnia(n - 1);
}

int main() {
    string imie;
    cout << "Jak masz na imie? ";
    getline(cin, imie);
    cout << "Czesc, " << imie << "!" << endl;

    int n;
    cout << "Podaj liczbe od 1 do 12: ";
    cin >> n;
    if (n < 1 || n > 12) {
        cout << "Poza zakresem." << endl;
        return 1;
    }
    for (int i = 1; i <= n; i++) {
        cout << i << "! = " << silnia(i) << endl;
    }

    string odwrocone = "";
    for (int i = imie.size() - 1; i >= 0; i--) odwrocone += imie[i];
    cout << "Twoje imie od tylu: " << odwrocone << endl;
    return 0;
}
