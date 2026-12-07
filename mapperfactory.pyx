# -*- coding: UTF-8 -*-

''' Functions for emulating MAPPER. 
'''

from mmu cimport Mapper

#from mapper import MAPPER
from mapper000 import MAPPER000
from mapper001 import MAPPER001
from mapper002 import MAPPER002
from mapper004 import MAPPER004
from mapper019 import MAPPER019
from mapper023 cimport MAPPER023
from mapper024 import MAPPER024
from mapper073 import MAPPER073
#import mappers


cdef _CreateMapper(int no):
    print(f"create Mapper {no}")
    if no == 0:
        return MAPPER000
    elif no == 1:
        return MAPPER001
    elif no == 2:
        return MAPPER002
    elif no == 4:
        return MAPPER004
    elif no == 19:
        return MAPPER019
    elif no == 23:
        return MAPPER023
    elif no == 24:
        return MAPPER024
    elif no == 73:
        return MAPPER073
    
def CreateMapper(int no):
    return _CreateMapper(no)

#def CreateMapper():
#    return CreateMapperC(Mapper)

    



        
