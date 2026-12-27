#include <iostream>

using namespace std;

int main() {
    int x;   
    for(int i = 0; i < 10000000; i++) {
        x++;
    }
    
    std::cout << x;
   
    return 0;
}