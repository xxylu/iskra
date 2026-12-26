#include <iostream>

using namespace std;

int main() {
    int x, y;
    
    int t[1000000];
    
    for(int i = 0; i < 1000000; i++) {
        t[i] = i;
        std::cout << t[i] << ' ';
    }
   
    return 0;
}